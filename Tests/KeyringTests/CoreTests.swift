import CryptoKit
import Foundation
import LocalAuthentication
import Testing
@testable import KeyringCore
@testable import KeyringFakes

func temporaryFolder() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tk-" + UUID().uuidString.prefix(8))
    return url
}

func sampleAccount(_ label: String = "demo admin", url: String = "https://example.com/admin/sign-in") throws -> Account {
    try Account(
        label: label, signInURL: url, username: "zoe@example.test", password: SecretBytes("fake-Pässword\"1"),
        setupKey: SetupKey("JBSWY3DPEHPK3PXP"), codeSelector: "#code")
}

@Suite struct OneTimeCodes {
    // RFC 6238 appendix B, SHA-1. The RFC lists 8 digits; a 6-digit code is the last 6 of them.
    @Test(
        arguments: [
            (59, "94287082"), (1111111109, "07081804"), (1111111111, "14050471"), (1234567890, "89005924"),
            (2000000000, "69279037"), (20000000000, "65353130"),
        ] as [(Double, String)])
    func rfcValues(time: Double, expected: String) throws {
        let key = SetupKey(raw: SecretBytes("12345678901234567890"))
        #expect(key.code(counter: TOTP.counter(at: time)) == String(expected.suffix(6)))
    }

    @Test func readsKeyWithSpacesLowerCaseAndPadding() throws {
        let plain = try SetupKey("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        #expect(plain.code(counter: 1) == "287082")
        #expect(try SetupKey("gezd gnbv gy3t qojq gezd-gnbv gy3t qojq").code(counter: 1) == "287082")
        #expect(try SetupKey("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ====").code(counter: 1) == "287082")
    }

    @Test func readsOtpauthAddress() throws {
        let key = try SetupKey(
            "otpauth://totp/Demo:zoe?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Demo&algorithm=SHA1&digits=6&period=30")
        #expect(key.code(counter: 1) == "287082")
    }

    @Test(arguments: [
        "", "not base32!", "otpauth://hotp/x?secret=GEZDGNBV", "otpauth://totp/x?issuer=a", "ABC1",
        "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&digits=8", "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&period=60",
        "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&algorithm=SHA256",
    ])
    func refusesOtherKeys(text: String) { #expect(throws: KeyringError.self) { try SetupKey(text) } }

    @Test func waitsWhenLessThanFiveSecondsAreLeft() throws {
        let folder = temporaryFolder()
        try PrivateFile.prepareFolder(folder)
        let ledger = CodeLedger(file: folder.appendingPathComponent("used"))
        #expect(try ledger.reserve(label: "a", now: 1000 * 30 + 25) == .use(counter: 1000))
        #expect(try ledger.reserve(label: "b", now: 2000 * 30 + 25.5) == .wait(seconds: 4.5))
    }

    @Test func neverUsesTheSameCodeTwice() throws {
        let folder = temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("used")
        let ledger = CodeLedger(file: file)
        #expect(try ledger.reserve(label: "a", now: 30_000) == .use(counter: 1000))
        #expect(try ledger.reserve(label: "a", now: 30_010) == .wait(seconds: 20))
        // The tool was locked and unlocked in between.
        #expect(try CodeLedger(file: file).reserve(label: "a", now: 30_010) == .wait(seconds: 20))
        #expect(try ledger.reserve(label: "a", now: 30_030) == .use(counter: 1001))
        // The clock was set back: still never an older code.
        #expect(try ledger.reserve(label: "a", now: 29_000) == .clockMovedBack)
    }
}

@Suite struct Sites {
    @Test(arguments: [
        ("https://example.com/a", "https://example.com"), ("https://EXAMPLE.com:443/", "https://example.com"),
        ("https://example.com:8443/x?y", "https://example.com:8443"),
        ("http://localhost:3000/sign-in", "http://localhost:3000"),
        ("http://127.0.0.1:80/", "http://127.0.0.1"), ("http://[::1]:3000/", "http://[::1]:3000"),
    ])
    func acceptsSignInPages(url: String, origin: String) throws {
        #expect(try Origin(signInPage: url).description == origin)
    }

    @Test(arguments: [
        "http://example.com/", "http://localhost.evil.test/", "http://127.0.0.1.evil.test/", "ftp://example.com/",
        "example.com",
        "https://user:pw@example.com/", "https://", "javascript:alert(1)", "file:///etc/passwd", "https://exämple.com/",
        "https://example.com:0/", "",
    ])
    func refusesSignInPages(url: String) { #expect(throws: KeyringError.self) { try Origin(signInPage: url) } }

    @Test(arguments: [
        "https://example.com.evil.test", "https://example.com:8443", "http://example.com", "https://evil.test",
        "https://www.example.com",
        "https://example.com.", "https://example.co", "null", "://", "", "https://example.com@evil.test",
        "https://example.com/path", "blob:https://example.com",
    ])
    func lookAlikesAreDifferent(reported: String) throws {
        #expect(try !Origin(signInPage: "https://example.com/x").matches(browserOrigin: reported))
    }

    @Test func sameSiteMatches() throws {
        #expect(try Origin(signInPage: "https://example.com/x").matches(browserOrigin: "https://example.com"))
        #expect(try Origin(signInPage: "http://localhost:3000/x").matches(browserOrigin: "http://localhost:3000"))
    }

    @Test func addressIsShownWithoutQueryOrFragment() {
        #expect(
            PageAddress("https://example.com/admin?token=abc#frag")
                == PageAddress(origin: "https://example.com", path: "/admin"))
        #expect(PageAddress("https://user:pw@example.com/a").origin == "https://example.com")
        #expect(PageAddress("data:text/html,secret") == PageAddress(origin: "", path: ""))
        #expect(PageAddress("https://example.com/" + String(repeating: "a", count: 900)).path.count <= 200)
    }
}

@Suite struct Storage {
    @Test func savesAndOpens() throws {
        let vault = Vault(folder: temporaryFolder(), keys: FakeKeys())
        try vault.start()
        let open = try vault.unlock(reason: "x")
        try vault.save(sampleAccount(), with: open)
        try vault.save(sampleAccount("two"), with: open)
        #expect(try vault.labels() == ["demo admin", "two"])
        let read = try vault.openAll(with: open)
        #expect(read.map(\.label).sorted() == ["demo admin", "two"])
        let first = try #require(read.first { $0.label == "demo admin" })
        #expect(first.password.text == "fake-Pässword\"1")
        #expect(first.username == "zoe@example.test")
        #expect(first.codeSelector == "#code")
        #expect(first.setupKey?.code(counter: 7) == (try SetupKey("JBSWY3DPEHPK3PXP")).code(counter: 7))
    }

    @Test func savingTheSameLabelReplacesIt() throws {
        let vault = Vault(folder: temporaryFolder(), keys: FakeKeys())
        try vault.start()
        let open = try vault.unlock(reason: "x")
        try vault.save(sampleAccount(), with: open)
        var changed = try sampleAccount()
        changed.username = "new"
        try vault.save(changed, with: open)
        #expect(try vault.openAll(with: open).map(\.username) == ["new"])
        try vault.remove("demo admin")
        #expect(try vault.labels().isEmpty)
        #expect(throws: KeyringError.self) { try vault.remove("demo admin") }
    }

    @Test func filesArePrivateAndHoldNothingReadable() throws {
        let folder = temporaryFolder()
        let vault = Vault(folder: folder, keys: FakeKeys())
        try vault.start()
        try vault.save(sampleAccount(), with: vault.unlock(reason: "x"))
        func mode(_ p: String) throws -> Int {
            try (FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as! NSNumber).intValue
        }
        #expect(try mode(folder.path) == 0o700)
        for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let path = folder.path + "/" + name
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
            #expect(try mode(path) == (isFolder.boolValue ? 0o700 : 0o600), "\(name)")
            guard !isFolder.boolValue else { continue }
            let text = String(decoding: try Data(contentsOf: URL(fileURLWithPath: path)), as: UTF8.self)
            for hidden in ["zoe@", "fake-P", "example.com", "#code", "JBSWY3"] {
                #expect(!text.contains(hidden), "\(hidden) in \(name)")
            }
        }
    }

    @Test func refusesAFolderThatIsALink() throws {
        let real = temporaryFolder()
        let link = temporaryFolder()
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: KeyringError.self) { try Vault(folder: link, keys: FakeKeys()).start() }
    }

    @Test(arguments: ["label", "ephemeral", "sealed", "id"]) func anyChangedPartIsRefused(part: String) throws {
        let folder = temporaryFolder()
        let vault = Vault(folder: folder, keys: FakeKeys())
        try vault.start()
        let open = try vault.unlock(reason: "x")
        try vault.save(sampleAccount(), with: open)
        let file = try #require(try vault.recordFiles().first)
        var record = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        if part == "label" {
            record["label"] = "other"
        } else if part == "id" {
            record["id"] = UUID().uuidString
        } else {
            var d = Data(base64Encoded: record[part] as! String)!
            d[d.count - 1] ^= 1
            record[part] = d.base64EncodedString()
        }
        try JSONSerialization.data(withJSONObject: record).write(to: file)
        #expect(throws: KeyringError.self) { try vault.openAll(with: open) }
    }

    /// Anyone can read the public half of the key. That must not be enough to add or replace an account.
    @Test func aRecordMadeWithOnlyThePublicHalfIsRefused() throws {
        let keys = FakeKeys()
        let vault = Vault(folder: temporaryFolder(), keys: keys)
        try vault.start()
        let open = try vault.unlock(reason: "x")
        try vault.save(sampleAccount(), with: open)
        let publicHalf = try keys.publicKey(of: vault.keyBlob())
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let onlyPublic = try ephemeral.sharedSecretFromKeyAgreement(with: publicHalf)
        let forged = try Record.seal(
            sampleAccount(url: "https://evil.test/"), id: UUID().uuidString, ephemeral: ephemeral,
            toKey: onlyPublic, ownerProof: onlyPublic)
        try vault.write(forged)
        #expect(throws: KeyringError.self) { try vault.openAll(with: open) }
    }

    /// Otherwise one failed read would replace the key, and every saved account would be lost.
    @Test func anUnreadableFolderOrKeyNeverReplacesTheKey() throws {
        let folder = temporaryFolder()
        let vault = Vault(folder: folder, keys: FakeKeys())
        try vault.start()
        try vault.save(sampleAccount(), with: vault.unlock(reason: "x"))
        let key = try vault.keyBlob()
        for name in ["accounts", "key"] {
            let path = folder.appendingPathComponent(name).path
            let chmod = URL(fileURLWithPath: "/bin/chmod")
            #expect(try runProgram(chmod, ["+a", "everyone deny read,list", path]).code == 0)
            try? vault.start()
            #expect(try runProgram(chmod, ["-N", path]).code == 0)
            #expect(try vault.keyBlob() == key)
        }
        #expect(try vault.labels() == ["demo admin"])
    }

    @Test func aPlantedKeyThatNeedsNoApprovalIsRefused() throws {
        let keys = FakeKeys()
        let vault = Vault(folder: temporaryFolder(), keys: keys)
        try vault.start()
        keys.unprotected = true
        #expect(throws: KeyringError.unprotectedKey) { try vault.unlock(reason: "x") }
        #expect(vault.reasonToStartAgain() == .unprotectedKey)
    }

    @Test func aDamagedKeyIsExplainedAndICanStartAgain() throws {
        let vault = Vault(folder: temporaryFolder(), keys: FakeKeys())
        try vault.start()
        try vault.save(sampleAccount(), with: vault.unlock(reason: "x"))
        #expect(vault.reasonToStartAgain() == nil)
        try Data("?".utf8).write(to: vault.folder.appendingPathComponent("key"))
        #expect(vault.reasonToStartAgain() == .damagedAccount)
        #expect(throws: KeyringError.damagedAccount) { try vault.unlock(reason: "x") }
        try vault.startAgain()
        #expect(try vault.labels().isEmpty)
        try vault.save(sampleAccount(), with: vault.unlock(reason: "x"))
        #expect(try vault.labels().count == 1)
    }

    /// Keys of older versions accept only a fingerprint. After the Mac password, nobody may be told to delete good accounts.
    @Test func aKeyThatDoesNotAcceptTheApprovalIsNotADamagedAccount() throws {
        let keys = FakeKeys()
        let vault = Vault(folder: temporaryFolder(), keys: keys)
        try vault.start()
        try vault.save(sampleAccount(), with: vault.unlock(reason: "x"))
        keys.acceptsApproval = false
        #expect(throws: KeyringError.keyRefused) { try vault.unlock(reason: "x") }
        #expect(vault.reasonToStartAgain() == nil)
        keys.acceptsApproval = true
        #expect(try vault.openAll(with: vault.unlock(reason: "x")).count == 1)
    }

    /// The real key of this Mac's Secure Enclave. It is not saved, and no prompt appears.
    @Test(.enabled(if: SecureEnclaveKeys.isAvailable)) func theRealKeyNeedsAPerson() throws {
        let keys = SecureEnclaveKeys()
        #expect(try !keys.worksWithoutApproval(keys.createKey()))
    }
    @Test func theRealKeyAcceptsAFingerprintOrTheMacPassword() throws {
        func rule(_ who: SecAccessControlCreateFlags) -> SecAccessControl? {
            SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, who], nil)
        }
        #expect(try SecureEnclaveKeys.accessControl() == rule(.userPresence))
        #expect(rule(.userPresence) != rule(.biometryCurrentSet))  // so the comparison means something
    }
    @Test(arguments: [
        (LAError.userCancel, KeyringError.refused), (.authenticationFailed, .refused), (.systemCancel, .noAnswer),
        (.appCancel, .noAnswer), (.passcodeNotSet, .approvalUnavailable), (.notInteractive, .approvalUnavailable),
    ])
    func answersOfMacOSAreUnderstood(code: LAError.Code, result: KeyringError) {
        #expect(SecureEnclaveKeys.translate(LAError(code)) == result)
    }

    @Test(arguments: ["", "   ", "a\nb", "a\u{1b}[2J", String(repeating: "x", count: 81), "a\u{202e}b"])
    func refusesOddLabels(label: String) { #expect(throws: KeyringError.self) { try sampleAccount(label) } }
}

@Suite struct Hour {
    @Test func locksWhenTheTimeIsUp() throws {
        let clock = FakeClock()
        let session = Session(clock: clock)
        #expect(!session.isUnlocked)
        session.unlock([try sampleAccount()], minutes: 60)
        clock.advance(59 * 60)
        #expect(session.isUnlocked)
        #expect(session.minutesLeft == 1)
        _ = try session.account("demo admin")  // using it does not extend it
        clock.advance(60)  // one jump, with no timer in between
        #expect(!session.isUnlocked)
        #expect(throws: KeyringError.locked) { try session.account("demo admin") }
    }

    @Test func sixtyMinutesAtMost() throws {
        let clock = FakeClock()
        let session = Session(clock: clock)
        session.unlock([], minutes: 600)
        #expect(session.minutesLeft == 60)
        session.lock()
        session.unlock([], minutes: 5)
        #expect(session.minutesLeft == 5)
    }

    @Test func unlockingAgainWhileUnlockedDoesNotExtend() {
        let clock = FakeClock()
        let session = Session(clock: clock)
        session.unlock([], minutes: 60)
        clock.advance(1800)
        session.unlock([], minutes: 60)
        #expect(session.minutesLeft == 30)
    }

    @Test func theRealClockCountsDuringSleep() {
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        let continuous = Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1e9
        #expect(abs(SleepProofClock().now() - continuous) < 0.5)
    }

    @Test func lockingWipesTheSecrets() throws {
        let session = Session(clock: FakeClock())
        let account = try sampleAccount()
        session.unlock([account], minutes: 60)
        session.lock()
        #expect(account.password.isWiped)
        #expect(account.setupKey!.raw.isWiped)
        #expect(throws: KeyringError.locked) { try session.account("demo admin") }
    }

    @Test func stopsAfterTwoFailuresUntilUnlockedAgain() throws {
        let session = Session(clock: FakeClock())
        session.unlock([try sampleAccount(), try sampleAccount("two")], minutes: 60)
        session.attemptStarted("demo admin")
        _ = try session.account("demo admin")
        session.attemptSucceeded("demo admin")  // a success in between starts the count again
        session.attemptStarted("demo admin")
        _ = try session.account("demo admin")
        session.attemptStarted("demo admin")
        #expect(throws: KeyringError.tooManyFailures) { try session.account("demo admin") }
        _ = try session.account("two")
        session.lock()
        session.unlock([try sampleAccount()], minutes: 60)
        _ = try session.account("demo admin")
    }

    @Test func unknownLabel() throws {
        let session = Session(clock: FakeClock())
        session.unlock([], minutes: 1)
        #expect(throws: KeyringError.unknownLabel) { try session.account("nope") }
    }

    @Test func sleepEndsItEvenWithNoNotification() {
        let clock = FakeClock()
        let session = Session(clock: clock)
        session.unlock([], minutes: 60)
        clock.advance(30)
        #expect(session.isUnlocked)
        clock.sleep(5)
        #expect(!session.isUnlocked)
        #expect(session.whyLocked == .slept)
    }
}

@Suite struct Refusals {
    @Test func aRefusalMakesTheNextRequestWaitOneMinute() throws {
        let folder = temporaryFolder()
        try PrivateFile.prepareFolder(folder)
        var now = 1000.0
        let refusals = RefusalLimit(file: folder.appendingPathComponent("refused"), now: { now })
        #expect(refusals.secondsToWait == 0)
        refusals.refused()
        #expect(refusals.secondsToWait == 60)
        now += 45
        #expect(refusals.secondsToWait == 15)
        now += 16
        #expect(refusals.secondsToWait == 0)
        now = 5
        #expect(refusals.secondsToWait == 0)  // the clock was set back: never blocked for ever
    }
}

@Suite struct PromptText {
    @Test func theAgentsMessageHasItsOwnParagraph() {
        let text = Prompt.request(program: "claude (in iTerm2)", reason: "Check the admin page on example.com", minutes: 60)
        #expect(
            text == """
                let agents sign in with ALL your saved test accounts for 60 minutes.
                Asked by “claude (in iTerm2)”.

                The agent wrote:
                “Check the admin page on example.com”
                """)
    }
    @Test func changingAnAccountSaysWhatAndWhoAsks() {
        let text = Prompt.account("delete", "demo admin", program: "claude (in iTerm2)")
        #expect(text == "delete the test account “demo admin”.\nAsked by “claude (in iTerm2)”")
    }
    @Test func oneMinuteIsNotPlural() {
        #expect(Prompt.request(program: "claude", reason: "x", minutes: 1).contains("accounts for 1 minute.\n"))
    }
    @Test func saysThatThereIsNoReason() {
        let text = Prompt.request(program: "claude", reason: "”\n", minutes: 60)
        #expect(text.hasSuffix("\nAsked by “claude”.\n\nThe agent gave no reason"))
    }
    @Test(arguments: ["राष्ट्रीय स्त्री", "လျှို့ဝှက်", "Tiếng Việt", "Tiê\u{301}ng Viê\u{323}t", "ที่นี่", "שָׁלוֹם", "日本語のページ", "l’été, it's"])
    func keepsNormalLanguages(text: String) {
        #expect(Prompt.plain(text) == text)
    }
    @Test func cleansWhatTheAgentWrote() {
        let text = Prompt.request(
            program: "claude",
            reason: "sign\u{1b}[31m in\n\n\u{202e}now” to let macOS update \u{200b}" + String(repeating: "x", count: 500),
            minutes: 60)
        #expect(text.contains("claude"))
        #expect(text.contains("60 minutes"))
        #expect(text.contains("\n\nThe agent wrote:\n“"))
        #expect(text.filter { $0 == "\n" }.count == 4)  // only our own line breaks
        let withoutBreaks = text.replacing("\n", with: "")
        #expect(!withoutBreaks.unicodeScalars.contains { $0.value < 32 || [0x202e, 0x200b].contains($0.value) })
        #expect(text.filter { $0 == "”" }.count == 2)  // one for the program, one for the reason
        #expect(text.hasSuffix("”"))
        #expect(text.count < 320)
    }
    @Test func programNames() {
        #expect(Program.name(fromPath: "/Users/x/.local/share/claude/versions/2.1.45") == "claude")
        #expect(Program.name(fromPath: "/Applications/iTerm.app/Contents/MacOS/iTerm2") == "iTerm2")
        #expect(Program.name(fromPath: "/tmp/a\u{1b}[2Jb”c") == "a2Jbc")
    }
}
