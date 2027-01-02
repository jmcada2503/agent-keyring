import AppKit
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// `copy` and the clipboard. The clipboard of each test is a private one with its own name, never the real one of this Mac.
/// The test process reads it as another app would: the value comes from the background process.
@Suite struct CopyTests {
    private func appAccount(copySeconds: Double = 30) throws -> Tool {
        let tool = Tool()
        tool.settings.copySeconds = copySeconds
        return try tool.unlocked(url: "")
    }
    /// Returns how many seconds are left to paste it.
    @discardableResult private func copy(_ tool: Tool, _ credential: String) throws -> Int {
        let result = try tool.run("copy", "demo", credential, "--json")
        #expect(result.code == 0 && result.result == "copied", "\(result)")
        return result.json["seconds_to_paste"] as? Int ?? -1
    }

    @Test func eachCredentialCanBePastedOnce() throws {
        let tool = try appAccount()
        for (credential, value) in [("username", Fake.username), ("password", Fake.password)] {
            #expect(try copy(tool, credential) == 30)
            #expect(tool.clipboard.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            #expect(tool.clipboard.types?.contains(.init("org.nspasteboard.TransientType")) == true)
            #expect(tool.paste() == value)
            #expect(tool.paste() == value)  // the same paste: some apps read twice
            #expect(tool.clipboardIsEmpty(within: 2.5))
            #expect(tool.paste() == nil)
        }
        #expect(tool.log.contains("copy username") && tool.log.contains("copy password"))
        #expect(!tool.log.contains(Fake.usernameStart) && !tool.log.contains(Fake.passwordStart))
    }

    @Test func aCodeIsNeverCopiedTwice() throws {
        let tool = try appAccount()
        try copy(tool, "code")
        let first = tool.paste()
        #expect(first?.count == 6)
        try copy(tool, "code")  // waits for the next one
        let second = tool.paste()
        #expect(second?.count == 6 && second != first)
    }
    @Test func aCodeGoesWhenItExpires() throws {
        let tool = try appAccount()
        let seconds = try copy(tool, "code")
        #expect((3..<30).contains(seconds))
        #expect(tool.clipboardIsEmpty(within: Double(seconds) + 2))
    }
    @Test func withoutASetupKeyThereIsNoCode() throws {
        let tool = try Tool().unlocked(url: "", setupKey: "")
        #expect(try tool.run("copy", "demo", "code", "--json").result == "code_needed")
    }

    @Test func itIsRemovedWhenNobodyPastes() throws {
        let tool = try appAccount(copySeconds: 1)
        try copy(tool, "password")
        #expect(tool.clipboardIsEmpty(within: 5))
        #expect(tool.paste() == nil)
    }
    @Test func itIsRemovedWhenTheToolLocks() throws {
        let tool = try appAccount()
        try copy(tool, "password")
        #expect(try tool.run("lock").code == 0)
        #expect(tool.clipboardIsEmpty(within: 0))
    }
    @Test func itIsRemovedWhenTheToolLocksRightAfterAPaste() throws {
        let tool = try appAccount()
        try copy(tool, "password")
        #expect(tool.paste() == Fake.password)
        #expect(try tool.run("lock").code == 0)
        #expect(tool.clipboardIsEmpty(within: 0))
    }
    /// The clipboard holds only a promise until somebody reads it, so the value goes away together with the process.
    @Test func nothingIsLeftWhenTheProcessIsKilled() throws {
        let tool = try appAccount()
        try copy(tool, "password")
        let pid = try tool.sessionProcess()
        kill(pid, SIGKILL)
        #expect(tool.waitUntilStopped(pid))
        #expect(tool.paste() == nil)
    }

    @Test func aLaterCopyGetsItsOwnTime() throws {
        let tool = try appAccount(copySeconds: 4)
        try copy(tool, "username")
        sleep(3)
        try copy(tool, "password")
        sleep(2)
        #expect(tool.paste() == Fake.password)
    }
    @Test func whatAnotherAppCopiedSinceThenStays() throws {
        let tool = try appAccount(copySeconds: 1)
        try copy(tool, "password")
        tool.clipboard.clearContents()
        tool.clipboard.setString("from another app", forType: .string)
        sleep(2)
        #expect(try tool.run("lock").code == 0)
        #expect(tool.paste() == "from another app")
    }

    @Test(arguments: ["username", "password", "code"]) func aWebsiteAccountIsNeverCopied(credential: String) throws {
        let tool = try Tool().unlocked()
        let result = try tool.run("copy", "demo", credential, "--json")
        #expect(result.code == 2)
        #expect(result.result == "website_account")
        #expect(tool.clipboardIsEmpty(within: 0))
    }
    @Test func loginRefusesAnAppAccount() throws {
        let result = try appAccount().run("login", "demo", "--json")
        #expect(result.code == 2)
        #expect(result.result == "app_account")
    }
    @Test func copyNeedsAnUnlockedTool() throws {
        let tool = Tool()
        try tool.add("demo", url: "")
        #expect(try tool.run("copy", "demo", "password").code == 3)
        #expect(tool.clipboardIsEmpty(within: 0))
    }

    /// Otherwise an agent that got `edit` approved could copy the password of a website account.
    @Test func makingAnAppAccountOfAWebsiteAccountNeedsTheSecretsAgain() throws {
        let tool = Tool()
        try tool.add("one")
        let key = Fake.setupKey
        for (username, password, setupKey, code) in [
            ("u", "", "", 2), ("u", "p", "", 2), ("u", "", key, 2), ("", "p", key, 2), ("u", "p", key, 0),
        ] {
            tool.settings.form = .init(
                label: "one", signInURL: "", username: username, password: password, setupKey: setupKey)
            #expect(try tool.run("edit", "one").code == Int32(code))
        }
    }

    // MARK: What the person is told

    private static let warning = "Agents can copy and read its username, password and codes."

    @Test func savingAnAppAccountSaysThatAgentsCanReadIt() throws {
        let tool = Tool()
        try tool.add("one")
        #expect(tool.lastPrompt.hasPrefix("save the test account “one”.\n"))
        tool.settings.form = .init(label: "two", signInURL: "", username: "u", password: "p")
        let saved = try tool.run("add")
        // The label comes last, because somebody else may have chosen it.
        #expect(tool.lastPrompt.hasPrefix("save an app account. \(Self.warning) Label: “two”.\nAsked by"))
        #expect(saved.out.hasPrefix("Saved an app account. \(Self.warning) Label: “two”."))
    }
    @Test func makingAnAppAccountOfAWebsiteAccountAsksAgain() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.form = .init(
            label: "one", signInURL: "", username: "u", password: "p", setupKey: Fake.setupKey)
        let changed = try tool.run("edit", "one")
        #expect(tool.lastPrompt.hasPrefix("change a website account into an app account. \(Self.warning) Label: “one”."))
        #expect(changed.out.hasPrefix("Changed an app account. \(Self.warning) Label: “one”."))
        // It is an app account already, so only the normal prompt comes.
        let again = try tool.run("edit", "one")
        #expect(tool.lastPrompt.hasPrefix("change the test account “one”."))
        #expect(again.out.hasPrefix("Changed an app account."))
    }
    @Test func anAppAccountIsStoredWithAnEmptyAddress() throws {
        let account = try Account(
            label: "one", signInURL: "", username: "u", password: SecretBytes("p"), setupKey: nil, codeSelector: nil)
        #expect(account.origin == nil)
        #expect(account.packed().prefix(5) == Data([1, 0, 0, 0, 0]))
        #expect(try Account(label: "one", packed: account.packed()).origin == nil)
    }
}
