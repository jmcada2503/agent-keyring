import AppKit
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// Known fake secrets. Each starts with an unbroken run of letters and digits, which the leak test looks for everywhere, followed
/// by characters that are easy to get wrong.
enum Fake {
    static let passwordStart = "Fk7wQz9LmRt"
    static let usernameStart = "zoequill47"
    static let password = passwordStart + "!pä ss\"w&rd<9>"
    static let username = usernameStart + "+test@example.test"
    static let setupKey = "MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U"
}

/// Every command, and arguments that none of them may accept.
enum CommandLines {
    static let all = ["add", "edit", "remove", "list", "status", "request", "login", "copy", "lock", "log", "doctor"]
    static let wrong = [
        [], ["--version"],
        ["get", "one"], ["show", "one"], ["export", "one"], ["print", "one"], ["dump", "one"],
        ["reveal", "one"], ["show"],
        ["add", "one"], ["edit"], ["remove"], ["remove", "one", "two"],
        ["list", "one"], ["status", "--what"], ["lock", "now"], ["log", "--all"], ["doctor", "--port", "1"],
        ["request"], ["request", "--reason"], ["request", "--reason", " "], ["request", "--reason", "--json"],
        ["request", "--reason", "x", "--minutes", "0"], ["request", "--reason", "x", "--minutes", "61"],
        ["login"], ["login", "one", "two"], ["login", "one", "--port", "x"], ["login", "one", "--port", "70000"],
        ["login", "one", "--host", "10.0.0.1"],
        ["copy"], ["copy", "one"], ["copy", "one", "setup-key"], ["copy", "one", "password", "code"], ["copy", "one", "code", "--port", "1"],
    ]
}

/// How a program ended, and what it printed.
struct ProgramResult: CustomStringConvertible {
    let pid: pid_t
    let code: Int32
    let outData: Data
    let errData: Data
    var out: String { String(decoding: outData, as: UTF8.self) }
    var err: String { String(decoding: errData, as: UTF8.self) }
    var json: [String: Any] { (try? JSONSerialization.jsonObject(with: outData)) as? [String: Any] ?? [:] }
    /// The short code in the JSON answer.
    var result: String { json["result"] as? String ?? "-" }
    var description: String { "exit code \(code): \(out)\(err)" }
}

/// Runs a program to its end.
@discardableResult
func runProgram(_ program: URL, _ arguments: [String], environment: [String: String] = [:]) throws -> ProgramResult {
    let process = Process()
    let out = Pipe()
    let err = Pipe()
    process.executableURL = program
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    process.standardOutput = out
    process.standardError = err
    process.standardInput = FileHandle.nullDevice
    try process.run()
    var errData = Data()
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        errData = err.fileHandleForReading.readDataToEndOfFile()
        done.signal()
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    done.wait()
    process.waitUntilExit()
    return ProgramResult(
        pid: process.processIdentifier, code: process.terminationStatus, outData: outData, errData: errData)
}

/// The arguments and the environment of a process, as every program of this user can see them.
func argumentsAndEnvironment(of pid: pid_t) throws -> ProgramResult {
    try runProgram(URL(fileURLWithPath: "/bin/ps"), ["-Eww", "-o", "command=", "-p", "\(pid)"])
}

/// Runs the test-only program (software key, scripted answers) as a real process with its own folder.
final class Tool: @unchecked Sendable {
    private static let built = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/debug")
    /// The program that would be installed. The tests only read this file.
    static let installable = built.appendingPathComponent("agent-keyring")

    let folder = temporaryFolder()
    let config: URL
    let program: URL
    var settings: FakeSettings { didSet { save() } }
    private let lock = NSLock()
    private var results: [ProgramResult] = []

    init() {
        config = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tkc-" + UUID().uuidString.prefix(8))
        // Its own copy of the program, because `lock` stops every background process of the same program.
        let own = URL(fileURLWithPath: config.path + ".d")
        program = own.appendingPathComponent("agent-keyring-fake")
        try! FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: Self.built.appendingPathComponent("agent-keyring-fake"), to: program)
        settings = FakeSettings(folder: folder.path)
        save()
    }
    deinit {
        _ = try? run("lock")
        clipboard.releaseGlobally()
        for file in [folder, config, config.appendingPathExtension("prompts"), program.deletingLastPathComponent()] { try? FileManager.default.removeItem(at: file) }
    }
    private func save() { try! JSONEncoder().encode(settings).write(to: config, options: .atomic) }

    // MARK: Running commands

    @discardableResult
    func run(_ arguments: String..., environment: [String: String] = [:]) throws -> ProgramResult {
        try run(arguments, environment: environment)
    }
    func run(_ arguments: [String], environment: [String: String] = [:]) throws -> ProgramResult {
        let result = try runProgram(program, ["--config", config.path] + arguments, environment: environment)
        lock.withLock { results.append(result) }
        return result
    }
    var everythingPrinted: Data { lock.withLock { results.reduce(Data()) { $0 + $1.outData + $1.errData } } }
    var processes: [pid_t] { lock.withLock { results.map(\.pid) } }

    func add(
        _ label: String, url: String = "https://example.com/", password: String = Fake.password,
        setupKey: String = Fake.setupKey, codeSelector: String = ""
    ) throws {
        settings.form = AccountDraft(
            label: label, signInURL: url, username: Fake.username, password: password, setupKey: setupKey,
            codeSelector: codeSelector)
        let result = try run("add")
        #expect(result.code == 0, "\(result)")
    }
    /// Saves the account "demo" and unlocks the tool.
    @discardableResult
    func unlocked(
        url: String = "https://example.com/", password: String = Fake.password, setupKey: String = Fake.setupKey,
        codeSelector: String = ""
    ) throws -> Tool {
        try add("demo", url: url, password: password, setupKey: setupKey, codeSelector: codeSelector)
        let result = try run("request", "--reason", "test")
        #expect(result.code == 0, "\(result)")
        return self
    }
    /// Signs in with the account "demo" in the test browser.
    func login() async throws -> ProgramResult {
        let port = "\(TestBrowser.shared.port)"
        return try await Task.detached { try self.run("login", "demo", "--port", port, "--json") }.value
    }

    // MARK: Its clipboard

    var clipboard: NSPasteboard { NSPasteboard(name: .init(settings.clipboardName)) }
    /// Reads the clipboard as an app does when somebody pastes.
    func paste() -> String? { clipboard.string(forType: .string) }
    func clipboardIsEmpty(within seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !(clipboard.types ?? []).isEmpty {
            if Date() >= end { return false }
            usleep(50_000)
        }
        return true
    }

    // MARK: Looking at what it does

    var log: String { (try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? "" }
    /// The text of the last approval prompt.
    var lastPrompt: String { FakeKeys.prompts(config).last ?? "" }
    var socket: URL { folder.appendingPathComponent("socket") }

    func sessionProcess() throws -> pid_t {
        let connection = try SocketClient.connect(to: socket.path)
        defer { close(connection) }
        return Peer.pid(of: connection)
    }
    func waitUntilStopped(_ pid: pid_t, seconds: Double = 6) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if kill(pid, 0) != 0 { return true }
            usleep(50_000)
        }
        return false
    }
}
