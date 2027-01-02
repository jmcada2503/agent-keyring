import Foundation

/// add, edit and remove. Each one needs an approval, and locks the tool afterwards, so that the unlocked copy is never out of date.
extension App {
    private var refusals: RefusalLimit { RefusalLimit(file: app.file("refusals")) }
    private func prompt(_ what: String) throws -> OpenVault {
        try PromptGate.ask(app, vault, refusals, reason: Prompt.text(what, program: Program.describe(getppid())))
    }
    /// What the person must know about an account without a sign-in page. The label comes last, because others may have chosen it.
    private func appAccount(_ label: String) -> String {
        "an app account. Agents can copy and read its username, password and codes. Label: “\(Prompt.plain(label))”"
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
            let open = try prompt(
                "save " + (forApp ? appAccount(account.label) : "the test account “\(Prompt.plain(account.label))”"))
            defer { open.close() }
            try vault.save(account, with: open)
            label = account.label
        }
        guard saved else { throw KeyringError.cancelled }
        note("added", label)
        try lock()
        print("Saved \(forApp ? appAccount(label) : "“\(label)”"). The tool is locked. Reminder: test accounts only.")
    }

    func edit(_ label: String) throws {
        guard app.form.canAsk else { throw KeyringError.terminalNeeded }
        guard try vault.labels().contains(label) else { throw KeyringError.unknownLabel }
        let open = try prompt("change the test account “\(Prompt.plain(label))”")
        defer { open.close() }
        let old = try vault.open(label, with: open)
        defer { old.wipe() }
        let draft = AccountDraft(
            label: label, signInURL: old.signInURL, username: old.username, codeSelector: old.codeSelector ?? "")
        var forApp = false
        let saved = try app.form.run(draft, editing: true) { new in
            var new = new
            new.label = label
            let account = try Self.account(new, old: old)
            defer { account.wipe() }
            forApp = account.origin == nil
            // The first approval came before the form, so it did not say this.
            if forApp, old.origin != nil { try prompt("change a website account into " + appAccount(label)).close() }
            try vault.save(account, with: open)
        }
        guard saved else { throw KeyringError.cancelled }
        note("changed", label)
        try lock()
        print("Changed \(forApp ? appAccount(label) : "“\(label)”"). The tool is locked.")
    }

    static func account(_ d: AccountDraft, old: Account?) throws -> Account {
        if let old {
            // An agent could fill in the form too. So whoever changes where a saved secret is typed must know that secret. The same is
            // true for a website account that becomes an app account, because that one can be copied.
            let newSite = try Account.origin(of: d.signInURL) != old.origin
            let newCodeField = d.codeSelector != old.codeSelector ?? ""
            if newSite && d.password.isEmpty || (newSite || newCodeField) && old.setupKey != nil && d.setupKey.isEmpty {
                throw KeyringError.secretsNeededAgain
            }
        }
        let password = d.password.isEmpty ? SecretBytes(bytes: old?.password.data ?? Data()) : SecretBytes(d.password)
        let key =
            try d.setupKey.isEmpty
            ? old?.setupKey.map { SetupKey(raw: SecretBytes(bytes: $0.raw.data)) } : SetupKey(d.setupKey)
        return try Account(
            label: d.label, signInURL: d.signInURL, username: d.username, password: password, setupKey: key,
            codeSelector: d.codeSelector)
    }

    func remove(_ label: String) throws {
        guard try vault.labels().contains(label) else { throw KeyringError.unknownLabel }
        try prompt("delete the test account “\(Prompt.plain(label))”").close()
        try vault.remove(label)
        note("removed", label)
        try lock()
        print("Removed “\(label)”. The tool is locked.")
    }
}
