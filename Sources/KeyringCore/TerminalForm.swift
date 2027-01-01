import Carbon.HIToolbox
import Foundation

/// The form for `add` and `edit`. It uses the terminal's second screen, so nothing of it stays in the scrollback.
final class TerminalForm: AccountForm {
    private struct Field {
        let title: String, value: WritableKeyPath<AccountDraft, String>, hint: String
        var secret = false
    }
    private enum Key { case text(String), next, back, erase, clear, cancel, other }

    private static let warning = [
        "Test accounts only. Never save a personal account, a customer's account or a",
        "production password here: an agent that controls the browser could still read",
        "a password while it is being typed. An account without a sign-in page is for an app:",
        "agents can copy its username, password and codes, and read them.",
    ]
    private let terminal = STDIN_FILENO
    private var draft = AccountDraft(), fields: [Field] = [], title = "", message = ""
    /// The selected row. The one after the last field is Save.
    private var row = 0
    private var hidesTyping = false

    var canAsk: Bool { isatty(terminal) == 1 }

    func run(_ draft: AccountDraft, editing: Bool, save: (AccountDraft) throws -> Void) -> Bool {
        self.draft = draft
        fields = Self.fields(editing: editing)
        title = editing ? "change “\(draft.label)”" : "add a test account"
        row = 0
        message = ""

        var before = termios()
        tcgetattr(terminal, &before)
        var raw = before
        cfmakeraw(&raw)
        tcsetattr(terminal, TCSAFLUSH, &raw)
        write("\u{1b}[?1049h\u{1b}[?7l")  // second screen, no line wrapping
        defer {
            hideTyping(false)
            write("\u{1b}[?7h\u{1b}[?1049l")
            tcsetattr(terminal, TCSAFLUSH, &before)
        }

        while true {
            draw()
            switch readKey() {
            case .cancel: return false
            case .back: row = max(row - 1, 0)
            case .next where row < fields.count: row += 1
            case .next: if trySaving(save) { return true }
            case .text(let text): change { $0 += text }
            case .erase: change { $0 = String($0.dropLast()) }
            case .clear: change { $0 = "" }
            case .other: break
            }
        }
    }

    func confirmStartAgain(_ explanation: String) -> Bool {
        print("\(explanation)\n")
        print("Type “delete” to delete the saved accounts and start again, or press Enter to cancel: ", terminator: "")
        fflush(stdout)
        return readLine() == "delete"
    }

    private static func fields(editing: Bool) -> [Field] {
        let keep = "Leave it empty to keep the saved one."
        let label = Field(title: "Label", value: \.label, hint: "A name for this account. Agents can read it.")
        let others = [
            Field(
                title: "Sign-in page", value: \.signInURL,
                hint: "The page with the username and password fields, https://… Empty for an app."),
            Field(title: "Username", value: \.username, hint: ""),
            Field(title: "Password", value: \.password, hint: editing ? keep : "", secret: true),
            Field(
                title: "Authenticator setup key", value: \.setupKey,
                hint: editing ? keep : "Key or otpauth:// address, not the 6-digit code. Empty if no code is used.",
                secret: true),
            Field(
                title: "Code field (optional)", value: \.codeSelector,
                hint: "CSS selector, only if the code field is not found."),
        ]
        return editing ? others : [label] + others
    }

    private func change(_ edit: (inout String) -> Void) {
        if row < fields.count { edit(&draft[keyPath: fields[row].value]) }
    }

    private func trySaving(_ save: (AccountDraft) throws -> Void) -> Bool {
        message = "Saving. Approve it if macOS asks."
        draw()
        var tidy = draft
        for field in fields where !field.secret {
            tidy[keyPath: field.value] = tidy[keyPath: field.value].trimmingCharacters(in: .whitespaces)
        }
        do {
            try save(tidy)
            return true
        } catch {
            message = (error as? KeyringError ?? .internalError).message
            tcflush(terminal, TCIFLUSH)  // keys pressed while saving
            return false
        }
    }

    // MARK: The screen

    private func draw() {
        hideTyping(row < fields.count && fields[row].secret)
        var size = winsize()
        _ = ioctl(terminal, UInt(TIOCGWINSZ), &size)
        let room = max(Int(size.ws_col), 60) - 30
        let (bold, dim, selected, plain) = ("\u{1b}[1m", "\u{1b}[2m", "\u{1b}[7m", "\u{1b}[0m")
        let rememberCursor = "\u{1b}7"

        var lines = ["\(bold)Agent Keyring: \(title)\(plain)", ""] + Self.warning + [""]
        for (i, field) in fields.enumerated() {
            let value = draft[keyPath: field.value]
            let shown = String((field.secret ? String(repeating: "•", count: value.count) : value).suffix(room))
            let name = field.title.padding(toLength: 25, withPad: " ", startingAt: 0)
            lines.append(i == row ? "\(selected) \(name)\(plain) \(shown)\(rememberCursor)" : " \(name) \(shown)")
        }
        lines += ["", row == fields.count ? "\(selected) Save \(plain)\(rememberCursor)" : " Save ", ""]
        lines += [dim + (row < fields.count ? fields[row].hint : "Press Enter to save.") + plain, ""]
        lines += [dim + "Enter or ↓: next   ↑: back   Ctrl-U: clear the field   Esc: cancel" + plain, ""]
        lines += Self.wrap(message, 76)
        // Clear, draw, and go back to the remembered cursor.
        write("\u{1b}[H\u{1b}[2J" + lines.joined(separator: "\r\n") + "\u{1b}8")
    }

    private static func wrap(_ text: String, _ width: Int) -> [String] {
        text.split(separator: " ").reduce(into: [""]) { lines, word in
            if lines.last!.count + word.count >= width { lines.append("") }
            lines[lines.count - 1] += (lines.last!.isEmpty ? "" : " ") + word
        }
    }

    private func write(_ text: String) { try? FileHandle(fileDescriptor: terminal).write(contentsOf: Data(text.utf8)) }

    /// While this is on, macOS does not show the pressed keys to other apps. The window fields of macOS for passwords do the same.
    private func hideTyping(_ on: Bool) {
        guard on != hidesTyping else { return }
        hidesTyping = on
        _ = on ? EnableSecureEventInput() : DisableSecureEventInput()
    }

    // MARK: The keyboard

    private func readKey() -> Key {
        guard let byte = readByte() else { return .cancel }  // the terminal was closed
        switch byte {
        case 3: return .cancel  // Ctrl-C
        case 9, 10, 13: return .next  // Tab, Enter
        case 8, 127: return .erase
        case 21: return .clear  // Ctrl-U
        case 27: return readEscape()
        case 0..<32: return .other
        default:
            // The first byte of a UTF-8 character says how many follow.
            var bytes = [byte]
            for _ in 1..<max((~byte).leadingZeroBitCount, 1) { if let next = readByte() { bytes.append(next) } }
            let text = String(decoding: bytes, as: UTF8.self)
            return text.unicodeScalars.contains { $0.properties.generalCategory == .control } ? .other : .text(text)
        }
    }
    /// The Esc key sends one byte. Arrow keys send the same byte and then more.
    private func readEscape() -> Key {
        var input = pollfd(fd: terminal, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, 50) > 0 else { return .cancel }
        guard let kind = readByte(), kind == UInt8(ascii: "[") || kind == UInt8(ascii: "O") else { return .other }
        while let byte = readByte() {
            switch byte {
            case UInt8(ascii: "A"), UInt8(ascii: "Z"): return .back  // ↑, Shift-Tab
            case UInt8(ascii: "B"): return .next  // ↓
            case 0x40...0x7E: return .other
            default: continue
            }
        }
        return .cancel
    }
    private func readByte() -> UInt8? {
        var byte: UInt8 = 0
        return read(terminal, &byte, 1) == 1 ? byte : nil
    }
}
