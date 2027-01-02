import Foundation

/// The background process: asks the person, keeps the accounts in memory for the hour, and signs in or copies when asked.
/// It ends itself when it locks, so nothing stays in memory.
final class SessionProcess {
    private let app: AppEnvironment
    private let vault: Vault
    private let session: Session
    private let log: ActivityLog
    private let refusals: RefusalLimit
    private let ledger: CodeLedger
    private let onlyOne: ProcessLock
    private let listener: Int32

    private let loginTurn = NSLock()
    private let clipboardTurn = NSLock()
    private var copied: OncePaste?
    private let promptTurn = NSLock()
    private let endOnce = NSLock()
    private let checkTurn = NSLock()
    private var lastCheck: Double
    private var events: SystemEvents?
    private var sources: [DispatchSourceProtocol] = []

    /// Nil if another background process is already running, or the folder cannot be used.
    init?(_ app: AppEnvironment) {
        self.app = app
        vault = Vault(folder: app.folder, keys: app.keys)
        session = Session(clock: app.clock)
        log = ActivityLog(file: app.file("log"))
        refusals = RefusalLimit(file: app.file("refusals"))
        ledger = CodeLedger(file: app.file("used-codes"))
        guard (try? vault.prepareFolders()) != nil, let lock = ProcessLock(app.file("session.lock")) else { return nil }
        onlyOne = lock
        guard let socket = SocketClient.listen(at: app.file("socket").path) else { return nil }
        listener = socket
        lastCheck = app.clock.now()
    }

    func run() -> Never {
        lockWhenMacOSSaysSo()
        checkEverySecond()
        Thread.detachNewThread { [self] in
            while true {
                let fd = accept(listener, nil, nil)
                if fd >= 0 { Thread.detachNewThread { self.serve(fd) } } else { usleep(10_000) }
            }
        }
        RunLoop.main.run()
        _exit(0)
    }

    // MARK: Locking

    private func lockWhenMacOSSaysSo() {
        events = SystemEvents(screenLockName: app.screenLockName) { self.end($0) }
        for number in [SIGTERM, SIGHUP, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { self.end("it was told to stop, by agent-keyring lock or a log out") }
            source.resume()
            sources.append(source)
        }
    }

    private func checkEverySecond() {
        let started = app.clock.now()
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [self] in
            let reason = reasonToLock()
            if session.isUnlocked {
                if let reason { end(reason) }
            } else if let why = session.whyLocked {
                end(why.rawValue)
            } else if app.clock.now() - started > 120 {
                end("nobody used it")  // longer than a prompt stays open
            }
        }
        timer.resume()
        sources.append(timer)
    }

    private func reasonToLock() -> String? {
        checkTurn.lock()
        defer { checkTurn.unlock() }
        let now = app.clock.now()
        let gap = now - lastCheck
        lastCheck = now
        // Another program can pause this one while the screen locks.
        if gap > 5 { return "it was paused" }
        return app.reasonToLock()
    }

    /// Wipes the secrets and stops the process.
    private func end(_ reason: String) {
        endOnce.lock()  // never unlocked: the process ends here
        let wasUnlocked = session.isUnlocked || session.whyLocked != nil
        session.lock()
        clipboardTurn.lock()  // never unlocked either, so nothing can be copied after this
        copied?.remove()
        unlink(app.file("socket").path)
        if wasUnlocked { log.add(LogEntry(event: "locked", reason: reason)) }
        _exit(0)
    }

    // MARK: Answering

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        guard let uid = Peer.uid(of: fd), Peer.isAllowed(uid: uid) else { return }
        SocketClient.setTimeLimit(fd, seconds: 5)
        guard let line = SocketClient.readLine(fd, limit: 8_000),
            let request = try? JSONDecoder().decode(Request.self, from: line)
        else { return }
        let program = Program.describe(Peer.pid(of: fd))

        switch request.command {
        case "status":
            let open = session.isUnlocked
            send(
                Reply(ok: true, result: open ? "unlocked" : "locked", minutesLeft: session.minutesLeft),
                to: fd)
        case "request":
            let reply = unlock(request, program)
            send(reply, to: fd)
            if !reply.ok, reply.result != KeyringError.promptOpen.rawValue { end("not unlocked") }
        case "login":
            send(login(request, program), to: fd)
        case "copy":
            send(copy(request, program), to: fd)
        default:
            send(.failure(.usage), to: fd)
        }
    }

    private func send(_ reply: Reply, to fd: Int32) {
        if let data = try? JSONEncoder().encode(reply) { SocketClient.write(data, to: fd) }
    }

    // MARK: request

    private func unlock(_ request: Request, _ program: String) -> Reply {
        guard promptTurn.try() else { return .failure(.promptOpen) }
        defer { promptTurn.unlock() }
        if session.isUnlocked {
            return Reply(ok: true, result: "already_unlocked", minutesLeft: session.minutesLeft)
        }
        let minutes = request.minutes ?? Session.longest
        let reason = Prompt.plain(request.reason ?? "")
        var entry = LogEntry(event: "request", program: program, reason: reason)
        defer { log.add(entry) }
        do {
            try askAndUnlock(minutes, Prompt.request(program: program, reason: reason, minutes: minutes))
            entry.result = "unlocked for \(minutes) minutes"
            return Reply(ok: true, result: "unlocked", minutesLeft: session.minutesLeft)
        } catch {
            var reply = Reply.failure(error as? KeyringError ?? .internalError)
            if refusals.secondsToWait > 0 { reply.secondsToWait = refusals.secondsToWait }
            entry.result = reply.result
            return reply
        }
    }

    private func askAndUnlock(_ minutes: Int, _ text: String) throws {
        guard (1...Session.longest).contains(minutes) else { throw KeyringError.usage }
        guard try !vault.labels().isEmpty else { throw KeyringError.noAccounts }
        guard app.reasonToLock() == nil else { throw KeyringError.approvalUnavailable }
        let open = try PromptGate.ask(app, vault, refusals, reason: text)
        defer { open.close() }
        let accounts = try vault.openAll(with: open)
        guard app.reasonToLock() == nil else { throw KeyringError.approvalUnavailable }
        session.unlock(accounts, minutes: minutes)
    }

    // MARK: login

    private func login(_ request: Request, _ program: String) -> Reply {
        guard let label = request.label, let port = request.port, (1...65535).contains(port) else { return .failure(.usage) }
        loginTurn.lock()  // one sign-in or copy at a time
        defer { loginTurn.unlock() }
        if let reason = reasonToLock() { end(reason) }

        var outcome = SignIn.Outcome()
        do {
            let account = try session.account(label)
            guard let site = account.origin else { throw KeyringError.appAccount }
            let signIn = SignIn(
                account: account, site: site, port: port, session: session, ledger: ledger, timing: app.timing)
            outcome = try wait { await signIn.run() }
        } catch {
            outcome.error = error as? KeyringError ?? .internalError
        }

        let result = outcome.error?.rawValue ?? "signed_in"
        let origin = outcome.page?.origin
        let path = outcome.page?.path
        log.add(
            LogEntry(
                event: "login", program: program, label: CleanText.clean(label, limit: 80), origin: origin, path: path,
                result: result))
        return Reply(ok: outcome.error == nil, result: result, origin: origin, path: path)
    }
    /// Runs asynchronous work to its end on this thread.
    private func wait<T>(for work: @escaping () async throws -> T) throws -> T {
        var result: Result<T, Error>!
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { result = .success(try await work()) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result.get()
    }

    // MARK: copy

    private func copy(_ request: Request, _ program: String) -> Reply {
        guard let label = request.label, let credential = request.credential else { return .failure(.usage) }
        loginTurn.lock()  // both use the next code
        defer { loginTurn.unlock() }
        if let reason = reasonToLock() { end(reason) }

        var reply = Reply(ok: true, result: "copied")
        do {
            let account = try session.account(label)
            // An agent can read what is on the clipboard, and it must never get the credentials of a website.
            guard account.origin == nil else { throw KeyringError.websiteAccount }
            let value = try value(of: credential, in: account)
            var seconds = app.timing.copy
            if credential == .code { seconds = min(seconds, TOTP.secondsLeft(at: Date().timeIntervalSince1970)) }
            try DispatchQueue.main.sync { try putOnClipboard(value, for: seconds) }
            reply.secondsToPaste = Int(seconds)
        } catch {
            reply = .failure(error as? KeyringError ?? .internalError)
        }
        log.add(
            LogEntry(
                event: "copy \(credential.rawValue)", program: program, label: CleanText.clean(label, limit: 80),
                result: reply.result))
        return reply
    }

    private func value(of credential: Credential, in account: Account) throws -> SecretBytes {
        switch credential {
        case .username: SecretBytes(account.username)
        case .password: SecretBytes(bytes: account.password.data)
        case .code: SecretBytes(try wait { [self] in try await ledger.nextCode(for: account, in: session) })
        }
    }

    private func putOnClipboard(_ value: SecretBytes, for seconds: Double) throws {
        clipboardTurn.lock()
        defer { clipboardTurn.unlock() }
        copied?.remove()
        let new = OncePaste(value, on: app.clipboard())
        copied = new
        try new.offer(seconds: seconds)
    }
}
