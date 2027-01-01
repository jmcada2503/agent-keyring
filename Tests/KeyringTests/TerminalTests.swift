import Foundation
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// A command that runs in a terminal of its own, where the test presses the keys.
private final class Typing: @unchecked Sendable {
    static let up = "\u{1b}[A", down = "\u{1b}[B", escape = "\u{1b}", clear = "\u{15}", erase = "\u{7f}"
    private let process = Process()
    private var keyboard: Int32 = -1, terminal: Int32 = -1
    private let lock = NSLock()
    private var shown = Data()

    init(_ tool: Tool, _ arguments: String...) throws {
        tool.settings.realForm = true
        openpty(&keyboard, &terminal, nil, nil, nil)
        process.executableURL = tool.program
        process.arguments = ["--config", tool.config.path] + arguments
        process.standardInput = FileHandle(fileDescriptor: terminal)
        process.standardOutput = FileHandle(fileDescriptor: terminal)
        process.standardError = FileHandle(fileDescriptor: terminal)
        let keyboard = keyboard
        Thread.detachNewThread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = read(keyboard, &buffer, buffer.count), n > 0 {
                guard let self else { return }
                self.lock.withLock { self.shown.append(contentsOf: buffer[..<n]) }
            }
        }
        try process.run()
    }
    deinit {
        if process.isRunning { process.terminate() }
        close(terminal)
        close(keyboard)
    }

    /// Everything that the terminal showed since the start.
    var screen: String { lock.withLock { String(decoding: shown, as: UTF8.self) } }

    /// Waits until the terminal shows the text, and then presses the keys.
    func when(_ text: String, press keys: String) {
        let end = Date().addingTimeInterval(20)
        while !screen.contains(text), Date() < end { usleep(20_000) }
        #expect(screen.contains(text), "\(text)")
        _ = keys.withCString { write(keyboard, $0, strlen($0)) }
    }
    func exitCode() -> Int32 {
        process.waitUntilExit()
        return process.terminationStatus
    }
    /// True if the terminal shows typed text again, as it did before.
    var isNormal: Bool {
        var settings = termios()
        tcgetattr(terminal, &settings)
        return settings.c_lflag & tcflag_t(ECHO) != 0 && settings.c_lflag & tcflag_t(ICANON) != 0
    }
}

@Suite struct TerminalFormTests {
    private func account(_ tool: Tool) throws -> Account {
        let vault = Vault(folder: tool.folder, keys: FakeKeys())
        return try vault.openAll(with: vault.unlock(reason: "x"))[0]
    }
    private func expectNoSecrets(_ screen: String) {
        for secret in [Fake.passwordStart, Fake.setupKey] { #expect(!screen.contains(secret)) }
    }

    @Test func addSavesWhatWasTypedAndNeverShowsSecrets() throws {
        let tool = Tool()
        let typing = try Typing(tool, "add")
        typing.when(
            "Esc: cancel",
            press: "one\rhttps://example.com/x\r\(Fake.username)\r\(Fake.password)\r\(Fake.setupKey)\r#code\r\r")
        #expect(typing.exitCode() == 0)
        #expect(typing.isNormal)
        #expect(typing.screen.contains("Test accounts only"))
        #expect(typing.screen.contains("•••"))
        expectNoSecrets(typing.screen)
        let saved = try account(tool)
        #expect(saved.label == "one")
        #expect(saved.signInURL == "https://example.com/x")
        #expect(saved.username == Fake.username)
        #expect(saved.password.text == Fake.password)
        #expect(saved.setupKey != nil)
        #expect(saved.codeSelector == "#code")
    }

    @Test func aMistakeCanBeCorrected() throws {
        let tool = Tool()
        let typing = try Typing(tool, "add")
        typing.when("Esc: cancel", press: "one\rexample.com\ru\rpä\r\r\r\r")
        typing.when("full https://", press: String(repeating: Typing.up, count: 5) + Typing.clear + "https://example.com/")
        typing.when(
            "https://example.com/",
            press: Typing.down + "2" + Typing.down + Typing.erase + "b" + String(repeating: Typing.down, count: 3) + "\r")
        #expect(typing.exitCode() == 0)
        let saved = try account(tool)
        #expect(saved.signInURL == "https://example.com/")
        #expect(saved.username == "u2")
        #expect(saved.password.text == "pb")
    }

    @Test func editStartsWithTheSavedValuesButNotTheSecrets() throws {
        let tool = Tool()
        try tool.add("one")
        let typing = try Typing(tool, "edit", "one")
        typing.when("Esc: cancel", press: "new" + String(repeating: Typing.down, count: 5) + "\r")
        #expect(typing.exitCode() == 0)
        #expect(typing.screen.contains(Fake.username))
        #expect(!typing.screen.contains("•"))
        expectNoSecrets(typing.screen)
        let saved = try account(tool)
        #expect(saved.signInURL == "https://example.com/new")
        #expect(saved.password.text == Fake.password)
    }

    @Test(arguments: [Typing.escape, "\u{3}"]) func cancelSavesNothing(_ key: String) throws {
        let tool = Tool()
        let typing = try Typing(tool, "add")
        typing.when("Esc: cancel", press: "one\r")
        typing.when("username and password fields", press: key)
        #expect(typing.exitCode() == 4)
        #expect(typing.isNormal)
        #expect(try tool.run("list").out == "")
    }

    /// An agent normally runs commands without a terminal. It must not even cause an approval prompt.
    @Test func withoutATerminalNothingHappens() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.realForm = true
        tool.settings.answer = "refused"
        for command in [["add"], ["edit", "one"]] {
            let result = try tool.run(command)
            #expect(result.code == 2)
            #expect(result.err.contains("in a terminal"))
        }
        #expect(!FileManager.default.fileExists(atPath: tool.folder.appendingPathComponent("refusals").path))
    }

    @Test(arguments: [("yes", 4), ("delete", 0)]) func startingAgainNeedsTheWholeWord(_ word: String, _ code: Int32) throws {
        let tool = Tool()
        try tool.add("one")
        try Data("?".utf8).write(to: tool.folder.appendingPathComponent("key"))
        let typing = try Typing(tool, "add")
        typing.when("press Enter to cancel", press: word + "\n")
        if code == 0 { typing.when("Esc: cancel", press: "two\rhttps://example.com/\ru\rp\r\r\r\r") }
        #expect(typing.exitCode() == code)
        #expect(try tool.run("list").out == (code == 0 ? "two\n" : "one\n"))
    }
}
