import AppKit

/// What the person typed. The password and setup key are empty when they should stay as they are.
struct AccountDraft: Codable {
    var label: String, signInURL: String, username: String, password: String, setupKey: String
    var codeSelector = ""
}
protocol AccountForm {
    /// Calls `save` when the person presses Save and shows its error, until it succeeds. False if the person cancels.
    func run(_ draft: AccountDraft, editing: Bool, save: @escaping (AccountDraft) throws -> Void) throws -> Bool
    func confirmStartAgain(_ explanation: String) -> Bool
}

final class AccountWindow: NSObject, AccountForm, NSWindowDelegate {
    override init() {}
    private var fields: [String: NSTextField] = [:], message = NSTextField(wrappingLabelWithString: ""), saved = false
    private var save: ((AccountDraft) throws -> Void)?, saveButton: NSButton?

    private func prepare() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if app.mainMenu == nil {  // ⌘V, ⌘A and the like work only when a menu has them
            let edit = NSMenu(title: "Edit")
            for (title, action, key) in [
                ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
            ] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = edit
            let menu = NSMenu()
            menu.addItem(NSMenuItem())
            menu.addItem(item)
            app.mainMenu = menu
        }
        app.activate(ignoringOtherApps: true)
    }

    func makeWindow(_ draft: AccountDraft, editing: Bool) -> NSWindow {
        let kept = editing ? "Leave empty to keep the saved one" : ""
        let rows: [(key: String, title: String, value: String, hint: String, secret: Bool)] = [
            ("label", "Label", draft.label, "A name for this account. Agents can read it", false),
            ("url", "Sign-in page", draft.signInURL, "The page with the username and password fields, https://…", false),
            ("username", "Username", draft.username, "", false),
            ("password", "Password", "", kept, true),
            (
                "setupKey", "Authenticator setup key", "",
                editing ? kept : "Key or otpauth:// address. Empty if no code is used", true
            ),
            (
                "codeSelector", "Code field (optional)", draft.codeSelector,
                "CSS selector, only if the code field is not found", false
            ),
        ]
        let warning = NSTextField(
            wrappingLabelWithString:
                "Test accounts only. Never save a personal account, a customer's account or a production password here: an agent that controls the browser could still read a password while it is being typed."
        )
        warning.font = .boldSystemFont(ofSize: 13)
        warning.preferredMaxLayoutWidth = 540
        let grid = NSGridView()
        grid.rowSpacing = 9
        grid.columnSpacing = 10
        fields = [:]
        for row in rows {
            let field = row.secret ? NSSecureTextField(string: row.value) : NSTextField(string: row.value)
            field.placeholderString = row.hint
            field.setAccessibilityLabel(row.title)
            field.isAutomaticTextCompletionEnabled = false
            field.widthAnchor.constraint(equalToConstant: 370).isActive = true
            if row.key == "label", editing {
                field.isEditable = false
                field.isSelectable = true
                field.isBezeled = false
                field.drawsBackground = false
            }
            fields[row.key] = field
            let title = NSTextField(labelWithString: row.title)
            title.alignment = .right
            grid.addRow(with: [title, field])
        }
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        message.textColor = .systemRed
        message.preferredMaxLayoutWidth = 540
        message.stringValue = ""
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(pressedCancel))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: "Save with fingerprint", target: self, action: #selector(pressedSave))
        ok.keyEquivalent = "\r"
        saveButton = ok
        if editing { ok.title = "Save" }
        let buttons = NSStackView(views: [cancel, ok])
        let all = NSStackView(views: [warning, grid, message, buttons])
        all.orientation = .vertical
        all.alignment = .trailing
        all.spacing = 14
        all.edgeInsets = .init(top: 18, left: 20, bottom: 18, right: 20)
        warning.widthAnchor.constraint(equalToConstant: 560).isActive = true
        message.widthAnchor.constraint(equalToConstant: 560).isActive = true
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = editing ? "Agent Keyring: change a test account" : "Agent Keyring: add a test account"
        window.contentView = all
        window.setContentSize(all.fittingSize)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.initialFirstResponder = fields[editing ? "url" : "label"]
        return window
    }

    func run(_ draft: AccountDraft, editing: Bool, save: @escaping (AccountDraft) throws -> Void) throws -> Bool {
        prepare()
        self.save = save
        saved = false
        let window = makeWindow(draft, editing: editing)
        window.center()
        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.runModal(for: window)
        for key in ["password", "setupKey"] { fields[key]?.stringValue = "" }
        window.orderOut(nil)
        return saved
    }
    @objc private func pressedCancel() { NSApplication.shared.stopModal() }
    func windowWillClose(_ notification: Notification) { NSApplication.shared.stopModal() }
    @objc private func pressedSave() {
        func value(_ k: String) -> String { fields[k]?.stringValue ?? "" }
        func tidy(_ k: String) -> String { value(k).trimmingCharacters(in: .whitespacesAndNewlines) }
        let draft = AccountDraft(
            label: tidy("label"), signInURL: tidy("url"), username: tidy("username"), password: value("password"),
            setupKey: value("setupKey"), codeSelector: tidy("codeSelector"))
        saveButton?.isEnabled = false
        defer { saveButton?.isEnabled = true }
        do {
            try save?(draft)
            saved = true
            NSApplication.shared.stopModal()
        } catch { message.stringValue = (error as? KeyringError ?? .internalError).message }
    }
    func confirmStartAgain(_ explanation: String) -> Bool {
        prepare()
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Delete the saved accounts and start again?"
        alert.informativeText = explanation
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete and start again")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
