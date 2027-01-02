import Carbon.HIToolbox
import Foundation

/// The form for `add` and `edit`. It uses the terminal's second screen, so nothing of it stays in the scrollback.
final class TerminalForm: AccountForm {
    private struct Field {
        let title: String, value: WritableKeyPath<AccountDraft, String>, hint: String
        var secret = false
    }
    private enum Key { case text(String), enter, next, back, erase, clear, cancel, other }

    private static let warning =
        "Test accounts only. Never save a personal account, a customer's account or a production password here: "
        + "an agent that controls the browser could still read a password while it is being typed. "
        + "An account without a sign-in page is for an app: agents can copy its username, password and codes, and read them."
    private let keyboard = STDIN_FILENO, screen = STDOUT_FILENO
    private let writing = NSRecursiveLock()
    /// How the terminal was before the form opened.
    private var before = termios()
    private var draft = AccountDraft(), fields: [Field] = [], title = "", message = ""
    /// The selected row. The one after the last field is Save.
    private var row = 0
    private var hidesTyping = false
    /// True between the marks that the terminal puts around pasted text.
    private var isPasting = false
    /// A byte that was read too early.
    private var nextByte: UInt8?

    var canAsk: Bool { isatty(keyboard) == 1 && isatty(screen) == 1 }

    func run(_ draft: AccountDraft, editing: Bool, save: (AccountDraft) throws -> Void) -> Bool {
        self.draft = draft
        fields = Self.fields(editing: editing)
        title = editing ? "change “\(draft.label)”" : "add a test account"
        row = 0
        message = ""

        openScreen()
        let signals = closeScreenWhenStopped()
        defer {
            hideTyping(false)
            closeScreen()
            signals.forEach { $0.cancel() }
        }

        while true {
            draw()
            switch readKey() {
            case .cancel: return false
            case .back: row = max(row - 1, 0)
            case .enter where row == fields.count: if trySaving(save) { return true }
            case .next, .enter: row = min(row + 1, fields.count)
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
            Field(title: "Username", value: \.username, hint: editing ? keep : ""),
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
            tcflush(keyboard, TCIFLUSH)  // keys pressed while saving
            return false
        }
    }

    // MARK: The screen

    private func openScreen() {
        tcgetattr(keyboard, &before)
        var raw = before
        cfmakeraw(&raw)
        tcsetattr(keyboard, TCSAFLUSH, &raw)
        write("\u{1b}[?1049h\u{1b}[?7l\u{1b}[?2004h")  // second screen, no line wrapping, marks around pasted text
    }
    private func closeScreen() {
        write("\u{1b}[?2004l\u{1b}[?7h\u{1b}[?1049l")
        tcsetattr(keyboard, TCSAFLUSH, &before)
    }
    /// Another program can end this one. The terminal must work again then, too.
    private func closeScreenWhenStopped() -> [DispatchSourceSignal] {
        [SIGTERM, SIGHUP, SIGINT].map { number in
            signal(number, SIG_IGN)  // it arrives below instead
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [self] in
                writing.lock()  // for ever, so that nothing is drawn on the normal screen
                closeScreen()
                signal(number, SIG_DFL)
                kill(getpid(), number)
            }
            source.setCancelHandler { signal(number, SIG_DFL) }
            source.resume()
            return source
        }
    }

    private func draw() {
        hideTyping(row < fields.count && fields[row].secret)
        var size = winsize()
        _ = ioctl(screen, UInt(TIOCGWINSZ), &size)
        let rows = size.ws_row > 0 ? Int(size.ws_row) : 24
        let columns = size.ws_col > 0 ? Int(size.ws_col) : 80
        let (bold, dim, selected, plain) = ("\u{1b}[1m", "\u{1b}[2m", "\u{1b}[7m", "\u{1b}[0m")
        func paragraph(_ text: String, _ style: String = "") -> [String] {
            Self.wrap(text, min(columns, 78)).map { style + $0 + plain } + [""]
        }

        var lines = ["\(bold)Agent Keyring: \(title)\(plain)", ""] + paragraph(Self.warning)
        let current = lines.count + (row < fields.count ? row : row + 1)
        for (i, field) in fields.enumerated() {
            let value = draft[keyPath: field.value]
            var shown = field.secret ? String(repeating: "•", count: value.count) : value
            let room = max(columns - 30, 10)
            if shown.count > room { shown = "…" + shown.suffix(room - 1) }
            let name = field.title.padding(toLength: 25, withPad: " ", startingAt: 0)
            lines.append("\(i == row ? selected : "") \(name)\(plain) \(shown)")
        }
        lines += ["", "\(row == fields.count ? selected : "") Save \(plain)", ""]
        lines += paragraph(row < fields.count ? fields[row].hint : "Press Enter to save.", dim)
        lines += paragraph("Enter or ↓: next · ↑: back · Ctrl-U: clear the field · Esc: cancel", dim)
        lines += paragraph(message)

        // A small terminal shows the end, or what follows the selected line.
        let top = max(min(lines.count - rows, current), 0)
        let visible = lines[top...].prefix(rows).joined(separator: "\r\n")
        // The selected line comes last, so that the cursor stays behind it.
        write("\u{1b}[H\u{1b}[2J\(visible)\u{1b}[\(current - top + 1);1H\(lines[current])")
    }

    private static func wrap(_ text: String, _ width: Int) -> [String] {
        text.split(separator: " ").reduce(into: [""]) { lines, word in
            if lines.last!.count + word.count >= width { lines.append("") }
            lines[lines.count - 1] += (lines.last!.isEmpty ? "" : " ") + word
        }
    }

    private func write(_ text: String) {
        writing.withLock { try? FileHandle(fileDescriptor: screen).write(contentsOf: Data(text.utf8)) }
    }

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
        case 27: return readEscape()
        // A pasted line break must not go to the next field: the rest of a secret could then be read there.
        case 0..<32 where isPasting: return .other
        case 3: return .cancel  // Ctrl-C
        case 9: return .next  // Tab
        case 10, 13: return .enter
        case 8, 127: return .erase
        case 21: return .clear  // Ctrl-U
        case 0..<32: return .other
        default:
            // The first byte of a UTF-8 character says how many follow. If some are missing, the next byte is another key.
            var bytes = [byte]
            while bytes.count < (~byte).leadingZeroBitCount, let next = readByte() {
                guard next & 0xC0 == 0x80 else {
                    nextByte = next
                    break
                }
                bytes.append(next)
            }
            let text = String(decoding: bytes, as: UTF8.self)
            return text.unicodeScalars.contains { $0.properties.generalCategory == .control } ? .other : .text(text)
        }
    }
    /// The Esc key sends one byte. Arrow keys and the marks around pasted text start with the same byte.
    private func readEscape() -> Key {
        var input = pollfd(fd: keyboard, events: Int16(POLLIN), revents: 0)
        guard poll(&input, 1, 50) > 0, let kind = readByte() else { return .cancel }
        if kind == 27 { return readEscape() }  // Option with an arrow key, in some terminals
        guard kind == UInt8(ascii: "[") || kind == UInt8(ascii: "O") else { return .other }
        var number = ""
        while let byte = readByte() {
            switch byte {
            case UInt8(ascii: "A"), UInt8(ascii: "Z"): return .back  // ↑, Shift-Tab
            case UInt8(ascii: "B"): return .next  // ↓
            case 0x40...0x7E:
                if number == "200" { isPasting = true }
                if number == "201" { isPasting = false }
                return .other
            default: number.unicodeScalars.append(UnicodeScalar(byte))
            }
        }
        return .cancel
    }
    private func readByte() -> UInt8? {
        if let byte = nextByte {
            nextByte = nil
            return byte
        }
        var byte: UInt8 = 0
        return read(keyboard, &byte, 1) == 1 ? byte : nil
    }
}
