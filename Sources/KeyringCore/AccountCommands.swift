import AppKit
import Foundation

/// add, edit and remove. Each one needs a fingerprint, and locks the tool afterwards, so that the unlocked copy is never out of date.
extension App {
    private var refusals: RefusalLimit { RefusalLimit(file: app.file("refusals")) }
    private func prompt(_ what: String) throws -> OpenVault {
        try PromptGate.ask(app, vault, refusals, reason: "\(what). This was started by \(Program.describe(getppid()))")
    }
    private func note(_ event: String, _ label: String?) {
        ActivityLog(file: app.file("log")).add(LogEntry(event: event, program: Program.describe(getppid()), label: label))
    }

    func add() throws {
        try vault.start()
        if let problem = vault.reasonToStartAgain() {
            guard quietly({ app.form.confirmStartAgain(problem.message) }) else { throw KeyringError.cancelled }
            try lock()
            try vault.startAgain()
            note("started again", nil)
        }
        var label = ""
        let saved = try quietly {
            try app.form.run(
                AccountDraft(label: "", signInURL: "", username: "", password: "", setupKey: ""), editing: false
            ) { draft in
                let account = try Self.account(draft, old: nil)
                defer { account.wipe() }
                guard try !vault.labels().contains(account.label) else { throw KeyringError.labelTaken }
                let open = try prompt("save the test account “\(Prompt.plain(account.label))”")
                defer { open.close() }
                try vault.save(account, with: open)
                label = account.label
            }
        }
        guard saved else { throw KeyringError.cancelled }
        note("added", label)
        try lock()
        print("Saved “\(label)”. The tool is locked. Reminder: test accounts only.")
    }

    func edit(_ label: String) throws {
        guard try vault.labels().contains(label) else { throw KeyringError.unknownLabel }
        let open = try prompt("change the test account “\(Prompt.plain(label))”")
        defer { open.close() }
        let old = try vault.open(label, with: open)
        defer { old.wipe() }
        let draft = AccountDraft(
            label: label, signInURL: old.signInURL, username: old.username, password: "", setupKey: "",
            codeSelector: old.codeSelector ?? "")
        let saved = try quietly {
            try app.form.run(draft, editing: true) { new in
                var new = new
                new.label = label
                try vault.save(Self.account(new, old: old), with: open)
            }
        }
        guard saved else { throw KeyringError.cancelled }
        note("changed", label)
        try lock()
        print("Changed “\(label)”. The tool is locked.")
    }

    static func account(_ d: AccountDraft, old: Account?) throws -> Account {
        if let old, try Origin(signInPage: d.signInURL) != old.origin,
            d.password.isEmpty || (old.setupKey != nil && d.setupKey.isEmpty)
        {
            throw KeyringError.secretsNeededForNewSite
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

    /// While a window can hold a secret, nothing this process or a system library writes can reach the program that started it.
    private func quietly<T>(_ body: () throws -> T) rethrows -> T {
        Hardening.turnOffTracing()
        fflush(stdout)
        let out = dup(1)
        let err = dup(2)
        let null = open("/dev/null", O_WRONLY)
        dup2(null, 1)
        dup2(null, 2)
        close(null)
        defer {
            fflush(stdout)
            dup2(out, 1)
            dup2(err, 2)
            close(out)
            close(err)
        }
        return try body()
    }
}
