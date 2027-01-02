import Foundation

/// add, edit and remove. Each one needs an approval, and locks the tool afterwards, so that the unlocked copy is never out of date.
extension App {
    private var refusals: RefusalLimit { RefusalLimit(file: app.file("refusals")) }
    private func prompt(_ verb: String, _ label: String, forApp: Bool = false) throws -> OpenVault {
        let text = Prompt.account(verb, label, forApp: forApp, program: Program.describe(getppid()))
        return try PromptGate.ask(app, vault, refusals, reason: text)
    }
    private func note(_ event: String, _ label: String?) {
        ActivityLog(file: app.file("log")).add(LogEntry(event: event, program: Program.describe(getppid()), label: label))
    }

    func add() throws {
        guard app.form.canAsk else { throw KeyringError.terminalNeeded }
        try vault.start()
        if let problem = vault.reasonToStartAgain() {
            guard app.form.confirmStartAgain(problem.message) else { throw KeyringError.cancelled }
            try lock()
            try vault.startAgain()
            note("started again", nil)
        }
        var label = ""
        var forApp = false
        let saved = try app.form.run(AccountDraft(), editing: false) { draft in
            let account = try Self.account(draft, old: nil)
            defer { account.wipe() }
            guard try !vault.labels().contains(account.label) else { throw KeyringError.labelTaken }
            forApp = account.origin == nil
            let open = try prompt("save", account.label, forApp: forApp)
            defer { open.close() }
            try vault.save(account, with: open)
            label = account.label
        }
        guard saved else { throw KeyringError.cancelled }
        note("added", label)
        try lock()
        print("Saved \(forApp ? Prompt.appAccount(label) : "“\(label)”"). The tool is locked. Reminder: test accounts only.")
    }

    func edit(_ label: String) throws {
        guard app.form.canAsk else { throw KeyringError.terminalNeeded }
        guard try vault.labels().contains(label) else { throw KeyringError.unknownLabel }
        let open = try prompt("change", label)
        defer { open.close() }
        let old = try vault.open(label, with: open)
        defer { old.wipe() }
        let draft = AccountDraft(label: label, signInURL: old.signInURL, codeSelector: old.codeSelector ?? "")
        var forApp = false
        let saved = try app.form.run(draft, editing: true) { new in
            var new = new
            new.label = label
            let account = try Self.account(new, old: old)
            defer { account.wipe() }
            forApp = account.origin == nil
            // The first approval came before the form, so it did not say this.
            if forApp, old.origin != nil { try prompt("change a website account into", label, forApp: true).close() }
            try vault.save(account, with: open)
        }
        guard saved else { throw KeyringError.cancelled }
        note("changed", label)
        try lock()
        print("Changed \(forApp ? Prompt.appAccount(label) : "“\(label)”"). The tool is locked.")
    }

    static func account(_ d: AccountDraft, old: Account?) throws -> Account {
        if let old {
            // An agent could fill in the form too. So no saved value may go to another site, or to an app account, which can be copied,
            // and no code to another field.
            let newSite = try Account.origin(of: d.signInURL) != old.origin
            let newCodeField = !d.codeSelector.utf8.elementsEqual((old.codeSelector ?? "").utf8)
            if newSite && (d.username.isEmpty || d.password.isEmpty)
                || (newSite || newCodeField) && old.setupKey != nil && d.setupKey.isEmpty
            {
                throw KeyringError.secretsNeededAgain
            }
        }
        let password = d.password.isEmpty ? SecretBytes(bytes: old?.password.data ?? Data()) : SecretBytes(d.password)
        let key =
            try d.setupKey.isEmpty
            ? old?.setupKey.map { SetupKey(raw: SecretBytes(bytes: $0.raw.data)) } : SetupKey(d.setupKey)
        return try Account(
            label: d.label, signInURL: d.signInURL, username: d.username.isEmpty ? old?.username ?? "" : d.username,
            password: password, setupKey: key, codeSelector: d.codeSelector)
    }

    func remove(_ label: String) throws {
        guard try vault.labels().contains(label) else { throw KeyringError.unknownLabel }
        try prompt("delete", label).close()
        try vault.remove(label)
        note("removed", label)
        try lock()
        print("Removed “\(label)”. The tool is locked.")
    }
}
