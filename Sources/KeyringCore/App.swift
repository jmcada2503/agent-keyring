import AppKit

/// The parts that differ between the installed program and the test program.
struct AppEnvironment {
    var folder: URL, keys: KeyProvider, form: AccountForm, clock: SessionClock
    var screenLockName: String, reasonToLock: () -> String?, clipboard: () -> NSPasteboard, timing = Timing()
    /// Arguments that a background copy of this program needs before its own command. Empty in the installed program.
    var backgroundArguments: [String] = []
    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// The installed program. The folder comes from the user database and not from a variable.
    static func installed() -> AppEnvironment {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "/var/empty"
        return AppEnvironment(
            folder: URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/agent-keyring"),
            keys: SecureEnclaveKeys(),
            form: TerminalForm(), clock: SleepProofClock(), screenLockName: SystemEvents.realScreenLockName,
            reasonToLock: { SystemEvents.reasonToLock(session: SystemEvents.currentSession()) },
            clipboard: { .general })
    }
}

public struct App {
    let app: AppEnvironment, vault: Vault
    init(_ app: AppEnvironment) {
        self.app = app
        vault = Vault(folder: app.folder, keys: app.keys)
    }

    /// The installed program.
    public static func main() -> Never {
        prepareProcess()
        exit(App(.installed()).run(Array(CommandLine.arguments.dropFirst())))
    }
    /// Must be the first thing the program does.
    static func prepareProcess() {
        Hardening.dropEnvironment()
        Hardening.refuseCrashHandlers()
        Hardening.turnOffCoreDumps()
        signal(SIGPIPE, SIG_IGN)
    }

    struct Options {
        var label: String? = nil, credential: Credential? = nil, port = 9333, reason: String? = nil, minutes = 60
        var json = false, help = false
    }

    static func parse(_ arguments: [String]) throws -> (command: String, options: Options) {
        guard let command = arguments.first else { throw KeyringError.usage }
        var o = Options()
        var rest = Array(arguments.dropFirst())
        let allowed: [String: Set<String>] = [
            "add": [], "edit": ["label"], "remove": ["label"], "list": ["--json"], "status": ["--json"], "lock": ["--json"],
            "request": ["--json", "--reason", "--minutes"], "login": ["--json", "--port", "label"],
            "copy": ["--json", "label", "credential"], "log": [], "doctor": ["--json"],
        ]
        guard let mine = allowed[command] else { throw KeyringError.usage }
        if rest.contains("--help") || rest.contains("-h") {
            o.help = true
            return (command, o)
        }
        while !rest.isEmpty {
            let word = rest.removeFirst()
            func next() throws -> String {
                guard let value = rest.first, !value.hasPrefix("--") else { throw KeyringError.usage }
                return rest.removeFirst()
            }
            if word.hasPrefix("-") {
                guard mine.contains(word) else { throw KeyringError.usage }
                switch word {
                case "--json": o.json = true
                case "--reason": o.reason = try next()
                case "--minutes":
                    guard let n = Int(try next()), (1...60).contains(n) else { throw KeyringError.usage }
                    o.minutes = n
                default:
                    guard let n = Int(try next()), (1...65535).contains(n) else { throw KeyringError.usage }
                    o.port = n
                }
            } else if mine.contains("credential"), o.label != nil, o.credential == nil {
                guard let credential = Credential(rawValue: word) else { throw KeyringError.usage }
                o.credential = credential
            } else {
                guard mine.contains("label"), o.label == nil else { throw KeyringError.usage }
                o.label = word
            }
        }
        if mine.contains("label"), o.label == nil { throw KeyringError.usage }
        if mine.contains("credential"), o.credential == nil { throw KeyringError.usage }
        if command == "request", (o.reason ?? "").trimmingCharacters(in: .whitespaces).isEmpty { throw KeyringError.usage }
        return (command, o)
    }

    /// Runs one command and returns its exit code.
    func run(_ arguments: [String]) -> Int32 {
        if arguments == ["__session"] {
            if getsid(0) == getpid() { SessionProcess(app)?.run() }  // `lock` finds it by this
            return 1
        }
        if arguments == ["--help"] || arguments == ["-h"] || arguments == ["help"] {
            print(Help.main)
            return 0
        }
        do {
            let (command, o) = try Self.parse(arguments)
            if o.help {
                print(Help.commands[command]!)
                return 0
            }
            switch command {
            case "add": try add()
            case "edit": try edit(o.label!)
            case "remove": try remove(o.label!)
            case "list":
                let labels = try vault.labels()
                Output.answer(["ok": true, "labels": labels], text: labels.joined(separator: "\n"), json: o.json)
            case "status": status(json: o.json)
            case "request": return try request(o)
            case "login": return try login(o)
            case "copy": return try copy(o)
            case "lock":
                try lock()
                Output.answer(["ok": true, "result": "locked"], text: "Locked.", json: o.json)
            case "log": showLog()
            default: return Doctor(app: app, vault: vault).run(json: o.json)
            }
            return 0
        } catch {
            let error = error as? KeyringError ?? .internalError
            Output.failure(error, json: arguments.contains("--json"))
            return error.exitCode
        }
    }

    // MARK: Commands for agents

    /// Nil if nothing listens there, or if the other end is not this same program.
    private func connect() -> Int32? {
        guard let fd = try? SocketClient.connect(to: app.file("socket").path) else { return nil }
        if Program.path(of: Peer.pid(of: fd)) == Hardening.ownPath() { return fd }
        close(fd)
        return nil
    }

    private func status(json: Bool) {
        var reply: Reply?
        if let fd = connect() {
            defer { close(fd) }
            SocketClient.setTimeLimit(fd, seconds: 2)
            reply = try? SocketClient.ask(Request(command: "status"), on: fd)
        }
        let minutes = reply?.minutesLeft ?? 0
        Output.answer(
            ["ok": true, "unlocked": minutes > 0, "minutes_left": minutes],
            text: minutes > 0 ? "Unlocked, \(minutes) minutes left." : "Locked.", json: json)
    }

    private func request(_ options: Options) throws -> Int32 {
        let fd = try connectOrStart()
        defer { close(fd) }
        let request = Request(command: "request", reason: options.reason, minutes: options.minutes)
        let reply = try SocketClient.ask(request, on: fd)
        let minutes = reply.minutesLeft ?? 0
        let text =
            reply.result == "already_unlocked"
            ? "Already unlocked, \(minutes) minutes left. The time was not extended." : "Unlocked for \(minutes) minutes."
        return show(reply, text: text, json: options.json)
    }

    private func login(_ options: Options) throws -> Int32 {
        guard let fd = connect() else { throw KeyringError.locked }
        defer { close(fd) }
        let reply = try SocketClient.ask(Request(command: "login", label: options.label, port: options.port), on: fd)
        return show(reply, text: "Signed in. Page: \(reply.origin ?? "")\(reply.path ?? "")", json: options.json)
    }

    private func copy(_ options: Options) throws -> Int32 {
        guard let fd = connect() else { throw KeyringError.locked }
        defer { close(fd) }
        let request = Request(command: "copy", label: options.label, credential: options.credential)
        let reply = try SocketClient.ask(request, on: fd)
        let text = "Copied. It can be pasted once, in the next \(reply.secondsToPaste ?? 0) seconds."
        return show(reply, text: text, json: options.json)
    }

    private func connectOrStart() throws -> Int32 {
        try vault.prepareFolders()
        if let fd = connect() { return fd }
        try Hardening.startInBackground(app.backgroundArguments + ["__session"])
        for _ in 0..<100 {
            usleep(50_000)
            if let fd = connect() { return fd }
        }
        throw KeyringError.sessionUnavailable
    }

    /// Prints a reply and returns the exit code.
    private func show(_ reply: Reply, text: String, json: Bool) -> Int32 {
        guard reply.ok else {
            let error = KeyringError(rawValue: reply.result) ?? .internalError
            Output.failure(error, reply, json: json)
            return error.exitCode
        }
        let values: [String: Any] = ["ok": true, "result": reply.result]
        Output.answer(values.merging(Output.details(of: reply)) { $1 }, text: text, json: json)
        return 0
    }

    /// Stops every background process. It looks for the processes, because other programs can move the socket or keep it busy.
    func lock() throws {
        func sessions() -> [pid_t] { Program.running().filter { $0 != getpid() && getsid($0) == $0 } }
        // This command runs the same program. If it is not in the list, the list is wrong, and "Locked" could be false.
        guard Program.running().contains(getpid()) else { throw KeyringError.internalError }
        sessions().forEach { kill($0, SIGTERM) }
        for _ in 0..<40 where !sessions().isEmpty { usleep(50_000) }
        sessions().forEach { kill($0, SIGKILL) }
    }

    // MARK: Commands for the person, except add, edit and remove (see AccountCommands.swift)

    private func showLog() {
        let time = DateFormatter()
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for e in ActivityLog(file: app.file("log")).entries().suffix(200) {
            var parts = [time.string(from: e.time), e.event]
            if let label = e.label { parts.append("“\(label)”") }
            if let program = e.program { parts.append("by \(program)") }
            if let origin = e.origin { parts.append("on \(origin)\(e.path ?? "")") }
            if let result = e.result { parts.append(result) }
            if let reason = e.reason { parts.append("(\(reason))") }
            print(parts.map { CleanText.clean($0, limit: 300) }.joined(separator: "  "))
        }
    }
}
