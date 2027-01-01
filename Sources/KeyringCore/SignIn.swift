import Foundation

/// How long to wait, in seconds.
struct Timing {
    /// For the sign-in form, and for an answer after sending.
    var page = 20.0
    var result = 30.0
    /// How long the site may show a finished page without a form.
    var noForm = 8.0
    /// How long a page without a form must stay that way to count as signed in: on a new path, and on the same path.
    var calm = 1.5
    var calmSamePath = 4.0
    init() {}
}

/// Tells whether something has stayed true for a while.
struct Steady {
    private var since: Date?
    mutating func isTrue(_ condition: Bool, for seconds: Double) -> Bool {
        guard condition else {
            since = nil
            return false
        }
        let start = since ?? Date()
        since = start
        return Date().timeIntervalSince(start) > seconds
    }
}

/// One sign-in, one attempt.
final class SignIn {
    struct Outcome {
        var error: KeyringError?
        var page: PageAddress?
    }
    private struct Look {
        var here = false
        var password = false
        var code = false
        /// The form was sent from this document. False again after the browser loaded a new one.
        var sent = false
        var ready = false
        var busy = false
        /// The page shows a message that was not there before.
        var message = false

        /// The same form is back: in a new document, or with a new message.
        var showsRefusal: Bool { ready && !busy && (!sent || message) }
        var noForm: Bool { ready && !busy && !password && !code }
    }
    private enum Result { case codeStep, signedIn, rejected, unclear }

    private let account: Account
    private let port: Int
    private let session: Session
    private let ledger: CodeLedger
    private let timing: Timing

    private var page: CDP!
    private var address = PageAddress("")
    private var frameID = ""
    private let world = "k" + UUID().uuidString
    private var context: Int?

    init(account: Account, port: Int, session: Session, ledger: CodeLedger, timing: Timing) {
        self.account = account
        self.port = port
        self.session = session
        self.ledger = ledger
        self.timing = timing
    }

    func run() async -> Outcome {
        var failure: KeyringError?
        do { try await signIn() } catch { failure = error as? KeyringError ?? .browserUnreachable }
        if page != nil {
            if failure != nil { _ = try? await inPage("function(){K.clear()}", []) }
            _ = try? await frame()
            page.close()
        }
        if failure == nil { session.attemptSucceeded(account.label) }
        return Outcome(error: failure, page: address.origin.isEmpty ? nil : address)
    }

    private func signIn() async throws {
        try await findPage()
        try await waitForForm()
        // Counted before typing, and taken back only if the right fields were not there.
        session.attemptStarted(account.label)
        do {
            try await enter("password", account.password.text)
        } catch let error as KeyringError {
            if [.wrongSite, .noForm, .ambiguousForm].contains(error) { session.attemptNotSent(account.label) }
            throw error
        }
        switch try await resultOfPassword() {
        case .signedIn: return
        case .codeStep: break
        case .rejected: throw KeyringError.rejectedPassword
        case .unclear: throw account.setupKey == nil ? KeyringError.unclear : .noCodeStep
        }
        guard let key = account.setupKey else { throw KeyringError.codeNeeded }
        let code = try await nextCode(key)
        do { try await enter("code", code) } catch is CDP.Failed {}  // the page may have moved on already; the result decides
        switch try await resultOfCode() {
        case .signedIn: return
        case .rejected: throw KeyringError.rejectedCode
        case .codeStep, .unclear: throw KeyringError.unclear
        }
    }

    // MARK: Finding the page

    /// Prefers an open tab that shows the sign-in form of this account's site. Otherwise opens the saved page in a new tab.
    private func findPage() async throws {
        let mine = try await Browser.tabs(port).filter { account.origin.matches(browserOrigin: PageAddress($0.url).origin) }
        let path = PageAddress(account.signInURL).path
        for tab in mine.sorted(by: { a, _ in PageAddress(a.url).path == path }).prefix(8) {
            try await connect(tab)
            if let seen = try? await look(), seen.here, seen.password { return }
            page.close()
            page = nil
        }
        try await connect(await Browser.open(port, account.signInURL))
    }
    private func connect(_ tab: Browser.Tab) async throws {
        page = try CDP(port: port, target: tab.id)
        context = nil
        frameID = ""
        // Without this, a tab in the background gets no focus events, and pages behave differently there. It ends with the connection.
        _ = try? await page.call("Emulation.setFocusEmulationEnabled", ["enabled": true])
    }

    private func waitForForm() async throws {
        var elsewhere = Steady()
        var empty = Steady()
        var sawForm = false
        let found: Bool? = try await watch(for: timing.page) { [self] onSite, seen in
            // A new tab starts without an address, so only a finished page on another site counts as elsewhere.
            let onOtherSite = !onSite && seen.ready && !address.origin.isEmpty
            if elsewhere.isTrue(onOtherSite, for: 1) { throw KeyringError.wrongSite }
            if empty.isTrue(onSite && seen.ready && !seen.password, for: timing.noForm) { throw KeyringError.noForm }
            guard onSite, seen.password else { return nil }
            sawForm = true
            return await pageIsReady() ? true : nil
        }
        if found == nil { throw sawForm ? KeyringError.pageNotReady : .noForm }
    }
    /// Looks at the page again and again until `decide` has an answer. Nil when the time is up.
    private func watch<T>(for seconds: Double, _ decide: (_ onSite: Bool, _ seen: Look) async throws -> T?) async throws
        -> T?
    {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            try stillUnlocked()
            if let origin = try? await frame(), let seen = try? await look(),
                let answer = try await decide(account.origin.matches(browserOrigin: origin), seen)
            {
                return answer
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        return nil
    }
    private func pageIsReady() async -> Bool {
        let answer = try? await page.call("Runtime.evaluate", ["expression": PageScript.isReady, "returnByValue": true])
        return Self.value(answer) as? Bool ?? false
    }

    // MARK: Typing

    private func enter(_ kind: String, _ secret: String) async throws {
        try stillUnlocked()
        guard let origin = try? await frame(), account.origin.matches(browserOrigin: origin) else {
            throw KeyringError.wrongSite
        }
        let answer: Any?
        do {
            answer = try await inPage(
                "function(o,k,u,s,c){return K.enter(o,k,u,s,c)}",
                [account.origin.description, kind, kind == "password" ? account.username : "", secret, codeSelector])
        } catch let e as CDP.Failed {
            if e.connectionLost { throw KeyringError.unclear }
            if kind == "code" { throw e }
            return
        }
        guard let word = answer as? String, word != "sent" else { return }
        throw KeyringError(rawValue: word) ?? .internalError
    }
    private func nextCode(_ key: SetupKey) async throws -> String {
        while true {
            try stillUnlocked()
            switch try ledger.reserve(label: account.label, now: Date().timeIntervalSince1970) {
            case .use(let counter): return key.code(counter: counter)
            case .wait(let seconds): try await Task.sleep(for: .seconds(min(seconds + 0.05, 1)))
            case .clockMovedBack: throw KeyringError.clockMovedBack
            }
        }
    }
    private func stillUnlocked() throws { guard session.isUnlocked else { throw KeyringError.locked } }

    // MARK: Reading the result. Only yes-or-no facts leave the page.

    private func resultOfPassword() async throws -> Result {
        let path = address.path
        var refused = Steady()
        var gone = Steady()
        return try await watch(for: timing.result) { [self] onSite, seen in
            if onSite, seen.code, seen.ready { return .codeStep }
            if refused.isTrue(onSite && seen.password && seen.showsRefusal, for: 0.6) { return .rejected }
            // While the address stays the same, the code field may still be on its way.
            let signedIn = seen.noForm && (address.path != path || !onSite || account.setupKey == nil)
            return gone.isTrue(signedIn, for: timing.calm) ? .signedIn : nil
        } ?? .unclear
    }

    private func resultOfCode() async throws -> Result {
        let path = address.path
        var refused = Steady()
        var gone = Steady()
        return try await watch(for: timing.result) { [self] onSite, seen in
            if onSite, seen.password { return .rejected }  // back at the start
            if refused.isTrue(onSite && seen.code && seen.showsRefusal, for: 0.6) { return .rejected }
            let calm = address.path != path ? timing.calm : timing.calmSamePath
            return gone.isTrue(seen.noForm, for: calm) ? .signedIn : nil
        } ?? .unclear
    }

    // MARK: Page access

    private var codeSelector: String { account.codeSelector ?? "" }

    /// The origin of the main frame, as the browser itself states it.
    private func frame() async throws -> String {
        let tree = try await page.call("Page.getFrameTree")
        guard let frame = (tree["frameTree"] as? [String: Any])?["frame"] as? [String: Any], let id = frame["id"] as? String,
            let origin = frame["securityOrigin"] as? String
        else { throw CDP.Failed(connectionLost: false) }
        frameID = id
        address = PageAddress(frame["url"] as? String ?? "")
        return origin
    }
    private func look() async throws -> Look {
        let v =
            try await inPage("function(o,c){return K.look(o,c)}", [account.origin.description, codeSelector])
            as? [String: Any] ?? [:]
        func yes(_ k: String) -> Bool { v[k] as? Bool ?? false }
        return Look(
            here: yes("here"), password: yes("password"), code: yes("code"), sent: yes("sent"), ready: yes("ready"),
            busy: yes("busy"), message: yes("message"))
    }
    private static func value(_ answer: [String: Any]?) -> Any? { (answer?["result"] as? [String: Any])?["value"] }

    /// Calls a function of the page script, in the document that is there now.
    private func inPage(_ function: String, _ arguments: [Any]) async throws -> Any? {
        let world = try await scriptWorld()
        let answer = try await page.call(
            "Runtime.callFunctionOn",
            [
                "functionDeclaration": function, "executionContextId": world, "arguments": arguments.map { ["value": $0] },
                "returnByValue": true, "awaitPromise": true,
            ], seconds: 8)
        guard answer["exceptionDetails"] == nil else { throw CDP.Failed(connectionLost: false) }
        return Self.value(answer)
    }
    /// The isolated world that holds the page script. Each new document needs a new one.
    private func scriptWorld() async throws -> Int {
        if let context {
            let check = ["expression": "typeof K", "contextId": context, "returnByValue": true] as [String: Any]
            if Self.value(try? await page.call("Runtime.evaluate", check)) as? String == "object" { return context }
        }
        context = nil
        if frameID.isEmpty { _ = try await frame() }
        let made = try await page.call("Page.createIsolatedWorld", ["frameId": frameID, "worldName": world])
        guard let new = made["executionContextId"] as? Int else { throw CDP.Failed(connectionLost: false) }
        _ = try await page.call("Runtime.evaluate", ["expression": PageScript.source, "contextId": new])
        context = new
        return new
    }
}
