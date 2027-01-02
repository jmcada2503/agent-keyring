import Foundation
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// A command that runs in a terminal of its own, where the test presses the keys.
private final class Typing: @unchecked Sendable {
    static let up = "\u{1b}[A", down = "\u{1b}[B", escape = "\u{1b}", clear = "\u{15}", erase = "\u{7f}"
    /// What the terminal sends when the person pastes this text.
    static func paste(_ text: String) -> String { "\u{1b}[200~\(text)\u{1b}[201~" }
    private let tool: Tool  // deletes its program when it goes away
    private let process = Process()
    private var keyboard: Int32 = -1, terminal: Int32 = -1
    private let lock = NSLock()
    private var shown = Data()

    init(_ tool: Tool, _ arguments: String..., rows: UInt16 = 24, columns: UInt16 = 80) throws {
        self.tool = tool
        tool.settings.realForm = true
        var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        openpty(&keyboard, &terminal, nil, nil, &size)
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
        press(Array(keys.utf8))
    }
    func press(_ bytes: [UInt8]) { _ = write(keyboard, bytes, bytes.count) }
    /// How many bytes the next program in this terminal would read.
    var leftOver: Int32 {
        var count: Int32 = 0
        ioctl(terminal, 0x4004_667F, &count)  // FIONREAD, which Swift does not know
        return count
    }
    var isRunning: Bool { process.isRunning }
    func stop(with signal: Int32) { kill(process.processIdentifier, signal) }
    func exitCode() -> Int32 {
        let end = Date().addingTimeInterval(20)
        while isRunning, Date() < end { usleep(20_000) }
        if isRunning { stop(with: SIGKILL) }
        process.waitUntilExit()
        return process.terminationStatus
    }
    /// True if the terminal is as it was before: the first screen, and it shows typed text.
    var isNormal: Bool {
        for (on, off) in [("?1049h", "?1049l"), ("?2004h", "?2004l"), ("?7l", "?7h")] {
            guard screen.components(separatedBy: on).last!.contains(off) else { return false }
        }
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

    @Test func editShowsNeitherTheSavedUsernameNorTheSecretsAndKeepsThem() throws {
        let tool = Tool()
        try tool.add("one")
        let typing = try Typing(tool, "edit", "one")
        typing.when("Esc: cancel", press: "new" + String(repeating: Typing.down, count: 5) + "\r")
        #expect(typing.exitCode() == 0)
        #expect(typing.screen.contains("https://example.com/new"))
        #expect(!typing.screen.contains(Fake.usernameStart))
        #expect(!typing.screen.contains("•"))
        expectNoSecrets(typing.screen)
        let saved = try account(tool)
        #expect(saved.signInURL == "https://example.com/new")
        #expect(saved.username == Fake.username)
        #expect(saved.password.text == Fake.password)
    }

    @Test(arguments: [SIGTERM, SIGHUP, SIGINT]) func aStoppedFormPutsTheTerminalBack(_ signal: Int32) throws {
        let typing = try Typing(Tool(), "add")
        typing.when("Esc: cancel", press: "one\r\r\r")
        while !typing.screen.contains("\u{1b}[7m Password"), typing.isRunning { usleep(20_000) }
        typing.stop(with: signal)
        #expect(typing.exitCode() == signal)
        #expect(typing.isNormal)
    }

    /// Otherwise the second line of a setup key would land in the next field, where it can be read.
    @Test func lineBreaksAndTabsInPastedTextDoNotLeaveTheField() throws {
        let tool = Tool()
        let typing = try Typing(tool, "add")
        let (start, end) = (Fake.setupKey.prefix(16), Fake.setupKey.dropFirst(16))
        typing.when(
            "Esc: cancel",
            press: "one\rhttps://example.com/\ru\r" + Typing.paste(Fake.password + "\r\n") + "\r"
                + Typing.paste("\(start)\r\n\t\(end)\n") + "\r\r\r")
        #expect(typing.exitCode() == 0)
        #expect(!typing.screen.contains(end))
        expectNoSecrets(typing.screen)
        let saved = try account(tool)
        #expect(saved.password.text == Fake.password)
        #expect(saved.setupKey != nil)
        #expect(saved.codeSelector == nil)
    }

    @Test func longTextAccentsAndUnknownKeysWork() throws {
        let tool = Tool()
        let typing = try Typing(tool, "add")
        let username = "zoë 👩‍👩‍👧 e\u{301} 漢字"
        let password = String(repeating: "ä9👍", count: 140)
        let unknown = ["\u{1b}[3~", "\u{1b}[1;5C", "\u{1b}OP", "\u{1b}\u{1b}[C", "\u{1b}x", "\u{1}", "\u{85}"].joined()
        typing.when(
            "Esc: cancel",
            press: "one\rhttps://example.com/\r\(username)👍\(Typing.erase)\(unknown)\r\(Typing.paste(password))\r\r\r\r")
        #expect(typing.exitCode() == 0)
        let saved = try account(tool)
        #expect(Array(saved.username.utf8) == Array(username.utf8))
        #expect(saved.password.text == password)
    }

    @Test func anIncompleteCharacterDoesNotSwallowTheNextKey() throws {
        let typing = try Typing(Tool(), "add")
        typing.when("Esc: cancel", press: "one")
        typing.press([0xE2, 0x82] + Array("\r".utf8))
        typing.when("username and password fields", press: "x")
        typing.press([0xF0] + Array(Typing.paste("y").utf8) + [0xC3, 3])
        #expect(typing.exitCode() == 4)
    }

    /// The start of an address says where it leads, so it must be clear that it is missing.
    @Test func aShortenedValueSaysSo() throws {
        let typing = try Typing(Tool(), "add")
        typing.when("Esc: cancel", press: "one\rhttps://evil.test/\(String(repeating: "a", count: 40))https://example.com/")
        typing.when("\u{1b}[0m …", press: Typing.escape)
        #expect(typing.exitCode() == 4)
    }

    /// Otherwise they would reach the shell.
    @Test func keysThatAreLeftOverAreDropped() throws {
        let typing = try Typing(Tool(), "add")
        typing.when("Esc: cancel", press: "one\u{3}left over\n")
        #expect(typing.exitCode() == 4)
        #expect(typing.leftOver == 0)
    }

    /// Only Enter saves. One ↓ or Tab too many must not ask for an approval.
    @Test func movingPastTheLastFieldDoesNotSave() throws {
        let tool = Tool()
        try tool.add("one")
        let typing = try Typing(tool, "edit", "one")
        typing.when("Esc: cancel", press: String(repeating: Typing.down + "\t", count: 5))
        typing.when("Press Enter to save.", press: Typing.escape)
        #expect(typing.exitCode() == 4)
        #expect(!typing.screen.contains("Saving"))
    }

    @Test func aRefusedPromptKeepsTheFormOpen() throws {
        let tool = Tool()
        tool.settings.answer = "refused"
        let typing = try Typing(tool, "add")
        typing.when("Esc: cancel", press: "one\rhttps://example.com/\ru\rp\r\r\r\r")
        typing.when("The person refused", press: Typing.escape)
        #expect(typing.exitCode() == 4)
        #expect(typing.isNormal)
        #expect(try tool.run("list").out == "")
    }

    @Test func aSmallTerminalShowsTheSelectedField() throws {
        let typing = try Typing(Tool(), "add", rows: 8, columns: 40)
        typing.when("\u{1b}[7m Label", press: "one\r\r\r\r\r\r")
        typing.when("Press Enter to save.", press: Typing.escape)
        #expect(typing.exitCode() == 4)
        let form = typing.screen.components(separatedBy: "\u{1b}[?2004l")[0]
        for frame in form.components(separatedBy: "\u{1b}[2J").dropFirst() {
            #expect(frame.components(separatedBy: "\r\n").count <= 8)
            #expect(frame.contains("\u{1b}[7m"))
        }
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
