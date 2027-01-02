import Foundation
import os
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// Everything that the tool left somewhere, with the place where it was found.
private final class Evidence: @unchecked Sendable {
    struct Item {
        let place: String
        let data: Data
    }
    private let lock = NSLock()
    private var found: [Item] = []
    private var seen: Set<Data> = []
    private var knownTemporary: Set<String>
    private var sentCodes: Set<String> = []
    private static let temporary = URL(fileURLWithPath: NSTemporaryDirectory())

    init() { knownTemporary = Self.temporaryNames() }
    private static func temporaryNames() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? [])
    }

    var items: [Item] { lock.withLock { found } }
    var codes: Set<String> { lock.withLock { sentCodes } }
    func add(codes: Set<String>) { lock.withLock { sentCodes.formUnion(codes) } }
    func add(_ place: String, _ data: Data) {
        lock.withLock { if seen.insert(data).inserted { found.append(Item(place: place, data: data)) } }
    }

    /// Every file below the folder, with hidden files, leftovers and file names. Returns the names.
    @discardableResult func add(folder: URL, _ when: String) -> [String] {
        let names = (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted()
        add("file names, \(when)", Data(names.joined(separator: "\n").utf8))
        for name in names { add(file: folder.appendingPathComponent(name), "\(name), \(when)") }
        return names
    }
    private func add(file: URL, _ place: String, limit: Int64 = .max) {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < limit,
            let data = try? Data(contentsOf: file)
        else { return }
        add(place, data)
    }

    /// New files in the folder for temporary files. All programs of this user share it, so three kinds are left out: the folders (tk-) and
    /// configurations (tkc-) of these tests, which hold the scripted form and the browser profile, and the folders of `swift build`.
    func addTemporaryFiles(_ when: String) {
        let now = Self.temporaryNames()
        let new = lock.withLock {
            defer { knownTemporary.formUnion(now) }
            return now.subtracting(knownTemporary)
        }
        for name in new {
            let ours = ["tk-", "tkc-", "TemporaryDirectory."].contains { name.hasPrefix($0) } || name.contains(".sb-tkc-")
            if ours { continue }
            let top = Self.temporary.appendingPathComponent(name)
            let inside = FileManager.default.enumerator(atPath: top.path)?.prefix(200).compactMap { $0 as? String } ?? []
            for file in [top] + inside.map({ top.appendingPathComponent($0) }) {
                add(file: file, "temporary file \(file.path), \(when)", limit: 2_000_000)
            }
        }
    }
}

/// Looks at the arguments and the environment of the background process again and again.
private final class Watcher: @unchecked Sendable {
    private let lock = NSLock()
    private let ended = DispatchSemaphore(value: 0)
    private var stopped = false
    private var seen: Set<pid_t> = []

    init(_ tool: Tool, _ evidence: Evidence, _ place: String) {
        // Its own thread, because the other tests can keep all threads of the task pool busy.
        Thread.detachNewThread { [self] in
            while !lock.withLock({ stopped }) {
                if let pid = try? tool.sessionProcess(), pid > 0, let look = try? argumentsAndEnvironment(of: pid),
                    look.out.contains("__session")
                {
                    seen.insert(pid)
                    evidence.add(place, look.outData)
                }
                usleep(100_000)
            }
            ended.signal()
        }
    }
    /// Returns the background processes that it saw.
    func stop() -> Set<pid_t> {
        lock.withLock { stopped = true }
        ended.wait()
        return seen
    }
}

/// One tool that runs commands, checks how each one ends, and keeps what it leaves.
private final class Driver: @unchecked Sendable {
    let tool = Tool()
    let json: Bool
    let evidence: Evidence
    private(set) var sessions: Set<pid_t> = []
    /// For example "login done" and "login failed".
    private(set) var ran: Set<String> = []

    init(json: Bool, _ evidence: Evidence) {
        self.json = json
        self.evidence = evidence
    }

    /// `result` is checked with --json. The commands for the person have no --json, so there both forms run: with it they must refuse.
    func run(_ arguments: [String], _ code: Int32, _ result: String? = nil) async throws {
        let first = arguments.first ?? ""
        let helpOfACommand = arguments.count > 1 && arguments.last == "--help"
        let onlyText = ["", "add", "edit", "remove", "log", "--help", "-h", "help"].contains(first) || helpOfACommand
        guard json, !onlyText else {
            if json, !helpOfACommand { try await runOnce(arguments + ["--json"], 2) }
            try await runOnce(arguments, code)
            return
        }
        let answer = try await runOnce([first, "--json"] + arguments.dropFirst(), code)
        #expect(!answer.json.isEmpty, "\(arguments): \(answer)")
        if let result { #expect(answer.result == result, "\(arguments): \(answer)") }
    }
    @discardableResult private func runOnce(_ arguments: [String], _ code: Int32) async throws -> ProgramResult {
        let answer = try await Task.detached { [tool] in try tool.run(arguments) }.value
        #expect(answer.code == code, "\(arguments): \(answer)")
        ran.insert("\(arguments.first ?? "nothing") \(answer.code == 0 ? "done" : "failed")")
        evidence.addTemporaryFiles("after \(arguments.joined(separator: " "))")
        return answer
    }
    func run(all commands: [[String]], _ code: Int32) async throws {
        for command in commands { try await run(command, code) }
    }
    /// Runs a command and looks at the background process while it works.
    func runWatched(_ arguments: [String], _ code: Int32, _ result: String) async throws {
        let watcher = Watcher(tool, evidence, "arguments and environment, during \(arguments[0])")
        defer {
            let seen = watcher.stop()
            sessions.formUnion(seen)
            #expect(!seen.isEmpty, "The background process was not seen during \(arguments)")
        }
        try await run(arguments, code, result)
    }

    func form(
        _ label: String, _ url: String, password: String = Fake.password, key: String = Fake.setupKey,
        username: String = Fake.username
    ) {
        tool.settings.form = AccountDraft(
            label: label, signInURL: url, username: username, password: password, setupKey: key)
    }
    func add(_ label: String, _ url: String, password: String = Fake.password, key: String = Fake.setupKey) async throws {
        form(label, url, password: password, key: key)
        try await run(["add"], 0)
    }

    /// Notes the arguments and the environment of the background process, and returns its number.
    @discardableResult func noteSession(_ when: String) throws -> pid_t {
        let pid = try tool.sessionProcess()
        sessions.insert(pid)
        let look = try argumentsAndEnvironment(of: pid)
        #expect(look.out.contains("__session"), "ps shows nothing")
        evidence.add("arguments and environment, \(when)", look.outData)
        return pid
    }
    func noteFolder(_ when: String) -> [String] { evidence.add(folder: tool.folder, when) }
    /// What another app finds on the clipboard, once the tool has removed its own text.
    func noteClipboard(_ when: String) {
        #expect(tool.clipboardIsEmpty(within: 15), "\(when)")
        let clipboard = tool.clipboard
        let types = clipboard.types ?? []
        let text = types.map { "\($0.rawValue): \(clipboard.string(forType: $0) ?? "-")" }.joined(separator: "\n")
        evidence.add("clipboard, \(when)", Data("\(types.count) types\n\(text)".utf8))
    }
    /// The answer as the background process sends it, before the command line tool picks from it.
    func ask(_ message: String) throws {
        let connection = try SocketClient.connect(to: tool.socket.path)
        defer { close(connection) }
        SocketClient.write(Data(message.utf8), to: connection)
        evidence.add("socket answer to \(message)", SocketClient.readLine(connection, limit: 100_000) ?? Data())
    }
}

/// The messages in the log of macOS since the start of the test.
private struct SystemLog {
    private let start = Date()
    private let marker = "control-\(UUID().uuidString)"
    private static let subsystem = "local.agent-keyring.test"

    /// Writes two messages, which must be found later. Without them, an unreadable log would look like a clean one.
    init() {
        let logger = Logger(subsystem: Self.subsystem, category: "control")
        let marker = marker
        logger.notice("notice \(marker, privacy: .public)")
        logger.info("info \(marker, privacy: .public)")
    }

    private func entries(_ predicate: String) throws -> [[String: Any]] {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let since = time.string(from: start.addingTimeInterval(-1))
        let answer = try runProgram(
            URL(fileURLWithPath: "/usr/bin/log"),
            ["show", "--start", since, "--info", "--debug", "--style", "ndjson", "--predicate", predicate])
        let lines = answer.outData.split(separator: 10)
        let all = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
        return all.filter { $0["eventMessage"] != nil }
    }
    private func pid(_ entry: [String: Any]) -> pid_t { (entry["processID"] as? NSNumber)?.int32Value ?? 0 }

    /// Everything that the processes wrote. Each of `sessions` must have written something.
    func messages(of processes: Set<pid_t>, sessions: Set<pid_t>) throws -> [String] {
        let control = try entries("subsystem == \"\(Self.subsystem)\"").compactMap { $0["eventMessage"] as? String }
        #expect(
            control.contains("notice \(marker)") && control.contains("info \(marker)"),
            "The system log cannot be read here, so it was not checked: \(control)")
        let mine = try entries("process == \"agent-keyring-fake\"").filter { processes.contains(pid($0)) }
        #expect(
            Set(mine.map(pid)).isSuperset(of: sessions), "The system log has nothing from some background process")
        // macOS hides the text of NSLog and prints only this, so the search could not see a secret there. The tool must not use it at all.
        #expect(
            mine.allSatisfy { $0["eventMessage"] as? String != "<private>" },
            "Something was written to the system log that this test cannot read")
        let keys = ["eventMessage", "formatString", "subsystem", "category", "processImagePath", "activityName"]
        return mine.map { entry in keys.compactMap { entry[$0] as? String }.joined(separator: " | ") }
    }
}

@Suite(.serialized) struct LeakTests {
    @Test(.timeLimit(.minutes(3))) func nothingLeaks() async throws {
        let evidence = Evidence()
        let systemLog = SystemLog()
        let drivers = [true, false, true, false].map { Driver(json: $0, evidence) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for driver in drivers.prefix(2) { group.addTask { try await SignInSteps(driver).run() } }
            for driver in drivers.suffix(2) { group.addTask { try await RefusalSteps(driver).run() } }
            try await group.waitForAll()
        }
        evidence.addTemporaryFiles("at the end")
        for driver in drivers { evidence.add("printed (json: \(driver.json))", driver.tool.everythingPrinted) }

        try await Task.sleep(for: .seconds(1))
        let sessions = drivers.reduce(into: Set<pid_t>()) { $0.formUnion($1.sessions) }
        let processes = sessions.union(drivers.flatMap(\.tool.processes))
        let messages = try systemLog.messages(of: processes, sessions: sessions)
        evidence.add("system log", Data(messages.joined(separator: "\n").utf8))

        checkThatEverythingRan(drivers, evidence)
        search(evidence)
        print(
            "Leak test: \(evidence.items.count) pieces, \(evidence.codes.count) codes, \(messages.count) system log messages"
        )
    }

    /// Every command ran, every place was looked at, and where both ends are possible, both were seen.
    private func checkThatEverythingRan(_ drivers: [Driver], _ evidence: Evidence) {
        let ran = drivers.reduce(into: Set<String>()) { $0.formUnion($1.ran) }
        // The test program is not signed, so doctor always finds a problem.
        for command in CommandLines.all where command != "doctor" {
            #expect(ran.contains("\(command) done") && ran.contains("\(command) failed"), "\(command)")
        }
        #expect(ran.isSuperset(of: ["doctor failed", "--help done", "help done", "nothing failed", "export failed"]))
        #expect(evidence.codes.count >= 2, "\(evidence.codes)")  // both good sign-ins can fall in the same 30 seconds
        let places = evidence.items.map(\.place)
        for place in ["log.old", "accounts/", "used-codes", "socket answer", "arguments and environment", "printed", "clipboard"] {
            #expect(places.contains { $0.hasPrefix(place) }, "\(place) is not in \(places)")
        }
    }
    private func search(_ evidence: Evidence) {
        let secrets = Known.search(codes: evidence.codes)
        for item in evidence.items {
            for leak in secrets.find(in: item.data) { Issue.record("LEAK in \(item.place): \(leak)") }
            if item.place.hasPrefix("temporary file") { continue }
            for text in Known.pageSearch.find(in: item.data) { Issue.record("PAGE TEXT in \(item.place): \(text)") }
        }
    }

    // MARK: Proof that the collecting works

    /// `ps` hides the variables of programs that belong to macOS. This shows that it does show them for other programs, such as the test browser.
    @Test func psShowsVariables() throws {
        let text = try argumentsAndEnvironment(of: TestBrowser.shared.process.processIdentifier).out
        #expect(text.contains(" HOME=") && text.contains(" PATH="))
    }

    /// The same collecting as above, with secrets planted on purpose.
    @Test func findsWhatIsPlantedInFiles() throws {
        let folder = temporaryFolder()
        let loose = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("leak-control-" + UUID().uuidString)
        defer { for file in [folder, loose] { try? FileManager.default.removeItem(at: file) } }
        let accounts = folder.appendingPathComponent("accounts")
        try FileManager.default.createDirectory(at: accounts, withIntermediateDirectories: true)
        let evidence = Evidence()
        try Data(Fake.password.utf8).write(to: folder.appendingPathComponent("log.old"))
        try Data(Fake.username.utf8).base64EncodedData().write(to: accounts.appendingPathComponent(".new-1"))
        try Data().write(to: folder.appendingPathComponent(Fake.setupKey))
        try Known.raw(Fake.setupKey).write(to: loose)
        evidence.add(folder: folder, "control")
        evidence.addTemporaryFiles("control")

        func found(_ place: String) -> [String] {
            let items = evidence.items.filter { $0.place.contains(place) }
            return items.flatMap { Known.search().find(in: $0.data) }.map(\.secret)
        }
        #expect(found("log.old").contains("password"))
        #expect(found(".new-1").contains("username"))
        #expect(found("file names").contains("setup key"))
        #expect(found("leak-control-").contains("setup key bytes"))
    }
}

/// Each way a sign-in can end, and the other commands around it.
private struct SignInSteps {
    let driver: Driver
    var tool: Tool { driver.tool }
    let good = TestSite()
    let wrongPassword = TestSite()
    let wrongCode = TestSite()
    let getForm = TestSite()
    let moved = TestSite()
    let evil = TestSite()
    let port = ["--port", "\(TestBrowser.shared.port)"]
    init(_ driver: Driver) {
        self.driver = driver
        moved.evilPort = evil.port
    }

    func run() async throws {
        try await beforeAnythingIsSaved()
        try await save()
        try await editAndRemove()
        try await unlock()
        try await signIn()
        try await copy()
        try askTheBackgroundProcess()
        try await lookAfterSigningIn()
        try await lock()
        try await startANewLog()
    }

    private func beforeAnythingIsSaved() async throws {
        try await driver.run(all: [["list"], ["status"], ["lock"], ["log"]], 0)
        try await driver.run(["login", "good"], 3)
        try await driver.run(["request", "--reason", "x"], 10)
    }

    /// With everything that can be wrong with a form.
    private func save() async throws {
        let url = good.url("normal")
        tool.settings.copySeconds = 5
        tool.settings.form = nil
        try await driver.run(["add"], 4)
        driver.form("bad\u{202e}label", url)
        try await driver.run(["add"], 2)
        driver.form("good", "https://\(Fake.usernameStart):\(Fake.passwordStart)@example.test/\(Fake.setupKey)")
        try await driver.run(["add"], 2)
        driver.form("good", url, key: Fake.password)
        try await driver.run(["add"], 2)
        driver.form("good", url, password: "")
        try await driver.run(["add"], 2)

        try await driver.add("good", url)
        try await driver.add("wrong password", wrongPassword.url("normal"), password: Known.wrongPassword)
        try await driver.add("wrong code", wrongCode.url("normal"), key: Known.wrongKey)
        try await driver.add("getform", getForm.url("getform"))
        try await driver.add("moved", moved.url("redirect"))
        try await driver.add("old", "https://example.com/")
        try await driver.add("app", "")
        try await driver.add("gone", "https://example.com/")
        driver.form("good", url)
        try await driver.run(["add"], 2)  // the label is taken
    }

    private func editAndRemove() async throws {
        try await driver.run(["edit", "nobody"], 10)
        try await driver.run(["remove", "nobody"], 10)
        tool.settings.form = nil
        try await driver.run(["edit", "old"], 4)
        driver.form("old", "https://elsewhere.test/", password: "", key: "")
        try await driver.run(["edit", "old"], 2)
        driver.form("old", "https://example.com/new", password: Known.newPassword, username: Known.newUsername)
        try await driver.run(["edit", "old"], 0)
        try await driver.run(["remove", "gone"], 0)
    }

    private func unlock() async throws {
        try await driver.run(["login", "good"], 3, "locked")
        try await driver.run(["request", "--reason", "leak test"], 0, "unlocked")
        try driver.noteSession("after unlocking")
        try await driver.run(["request", "--reason", "more"], 0, "already_unlocked")
        _ = driver.noteFolder("unlocked")
    }

    private func signIn() async throws {
        try await driver.runWatched(["login", "good"] + port, 0, "signed_in")
        #expect(good.signedIn == 1)
        #expect(good.usedCodes.count == 1)
        let failures: [(label: String, code: Int32, result: String)] = [
            ("wrong password", 6, "rejected_password"), ("wrong password", 6, "rejected_password"),
            ("wrong password", 7, "too_many_failures"), ("wrong code", 6, "rejected_code"), ("getform", 8, "unsafe_form"),
            ("moved", 8, "wrong_site"), ("nobody", 10, "unknown_label"),
        ]
        for failure in failures { try await driver.run(["login", failure.label] + port, failure.code, failure.result) }
        #expect(wrongPassword.attempts == 2)
        #expect(wrongCode.attempts == 1)
        #expect(getForm.attempts + evil.attempts == 0)
        // Nothing there, and something that is not a browser.
        for port in ["1", "\(evil.port)"] {
            try await driver.run(["login", "good", "--port", port], 9, "browser_unreachable")
        }
        // The codes that the sites accepted, and also the refused ones.
        for site in [good, wrongCode] {
            let sent = site.everything.components(separatedBy: "{\"c\":\"").dropFirst().map { String($0.prefix(6)) }
            driver.evidence.add(codes: Set(sent))
        }
    }

    /// A copied value is pasted, or nobody pastes it. What `lock` does with it is in `lock` below.
    private func copy() async throws {
        for (credential, value) in [("username", Fake.username), ("password", Fake.password)] {
            try await driver.run(["copy", "app", credential], 0, "copied")
            #expect(tool.paste() == value)
            driver.noteClipboard("after pasting the \(credential)")
        }
        try await driver.run(["copy", "app", "code"], 0, "copied")
        driver.evidence.add(codes: [try #require(tool.paste())])
        driver.noteClipboard("after pasting the code")
        try await driver.run(["copy", "app", "password"], 0, "copied")
        driver.noteClipboard("after nobody pasted")
        try await driver.run(["copy", "good", "password"], 2, "website_account")
        try await driver.run(["copy", "nobody", "password"], 10, "unknown_label")
        try await driver.run(["login", "app"] + port, 2, "app_account")
        driver.noteClipboard("after refusals")
    }

    private func askTheBackgroundProcess() throws {
        try driver.ask("{\"command\":\"status\"}")
        try driver.ask("{\"command\":\"login\",\"label\":\"wrong password\",\"port\":\(TestBrowser.shared.port)}")
        try driver.ask("{\"command\":\"login\",\"label\":\"good\",\"port\":1}")
        try driver.ask("{\"command\":\"copy\",\"label\":\"app\",\"credential\":\"username\"}")
        try driver.ask("{\"command\":\"copy\",\"label\":\"good\",\"credential\":\"password\"}")
        try driver.ask("{\"command\":\"get\",\"label\":\"good\"}")
        try driver.ask("nonsense")
    }

    private func lookAfterSigningIn() async throws {
        try await driver.run(all: [["status"], ["list"], ["log"]], 0)
        try await driver.run(["doctor"], 11)
        try driver.noteSession("after signing in")
        #expect(driver.sessions.count == 1)
        _ = driver.noteFolder("unlocked, after signing in")
    }

    private func lock() async throws {
        let pid = try tool.sessionProcess()
        try await driver.run(["copy", "app", "password"], 0, "copied")
        #expect(tool.paste() == Fake.password)
        try await driver.run(["lock"], 0, "locked")
        #expect(tool.waitUntilStopped(pid))
        driver.noteClipboard("locked")
        _ = driver.noteFolder("locked")
        try await driver.run(all: [["status"], ["list"], ["log"], ["lock"]], 0)
        try await driver.run(["login", "good"] + port, 3, "locked")
        try await driver.run(["copy", "app", "password"], 3, "locked")
    }

    /// Makes the log so long that the tool starts a new one. The real entries stay at the start of the old one.
    private func startANewLog() async throws {
        let filler = String(repeating: "{\"time\":\"2026-01-01T00:00:00Z\",\"event\":\"filler\"}\n", count: 11_000)
        let log = try FileHandle(forWritingTo: tool.folder.appendingPathComponent("log"))
        try log.seekToEnd()
        try log.write(contentsOf: Data(filler.utf8))
        try log.close()
        try await driver.run(["remove", "getform"], 0)
        #expect(driver.noteFolder("with a new log").contains("log.old"))
        try await driver.run(["log"], 0)
    }
}

/// Refused and unavailable approvals, a damaged key, a damaged account, wrong commands and all help texts.
private struct RefusalSteps {
    let driver: Driver
    var tool: Tool { driver.tool }
    let url = "https://example.com/sign-in"
    let request = ["request", "--reason", "x"]
    init(_ driver: Driver) { self.driver = driver }

    func run() async throws {
        try await driver.add("one", url)
        try await refuseTheApproval()
        try await driver.run(all: CommandLines.wrong, 2)
        try await driver.run(all: [["--help"], ["-h"], ["help"]], 0)
        try await driver.run(all: CommandLines.all.map { [$0, "--help"] }, 0)
        try await damageTheKey()
        try await damageTheAccount()
    }

    private func refuseTheApproval() async throws {
        tool.settings.answer = "refused"
        tool.settings.promptSeconds = 1.2
        try await driver.runWatched(request, 4, "refused")
        try await driver.run(request, 5, "wait_after_refusal")
        driver.form("two", url)
        try await driver.run(["add"], 5)
        endTheWait()
        for command in [["add"], ["edit", "one"], ["remove", "one"]] {
            try await driver.run(command, 4)
            endTheWait()
        }
        let answers: [(String, Int32)] = [
            ("no_answer", 4), ("approval_unavailable", 11), ("key_refused", 11),
        ]
        for (answer, code) in answers {
            tool.settings.answer = answer
            try await driver.runWatched(request, code, answer)
            endTheWait()
        }
        tool.settings.answer = nil
        tool.settings.promptSeconds = 0
    }
    /// After a refusal the next prompt has to wait a minute, unless the note about it is gone.
    private func endTheWait() {
        _ = driver.noteFolder("after a refusal")
        unlink(tool.folder.appendingPathComponent("refusals").path)
    }

    private func damageTheKey() async throws {
        try Data("?".utf8).write(to: tool.folder.appendingPathComponent("key"))
        try await driver.run(request, 11, "damaged_account")
        driver.form("two", url)
        try await driver.run(["add"], 4)
        try await driver.run(["doctor"], 11)
        tool.settings.startAgain = true
        try await driver.run(["add"], 0)
    }

    private func damageTheAccount() async throws {
        let accounts = tool.folder.appendingPathComponent("accounts")
        let file = accounts.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: accounts.path)[0])
        let text = try String(contentsOf: file, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "\"two\"", with: "\"three\"").utf8).write(to: file)
        try await driver.run(request, 11, "damaged_account")
        try await driver.run(["edit", "three"], 11)
        try Data("{".utf8).write(to: file)
        try await driver.run(["list"], 11)
        _ = driver.noteFolder("damaged")
    }
}
