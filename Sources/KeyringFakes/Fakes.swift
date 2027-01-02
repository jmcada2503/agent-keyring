import AppKit
import CryptoKit
@testable import KeyringCore

/// TESTS ONLY. A software key with scripted answers. This module is not linked into the installed program.
final class FakeKeys: KeyProvider {
    var answer: KeyringError?
    var delay = 0.0
    var unprotected = false
    /// False acts like a key that wants a fingerprint when the person gave the password.
    var acceptsApproval = true
    /// If set, `answer` and `delay` are read from this file for every prompt.
    var config: URL?

    private static func promptFile(_ config: URL) -> URL { config.appendingPathExtension("prompts") }
    /// The text of every prompt so far.
    static func prompts(_ config: URL) -> [String] {
        (try? String(contentsOf: promptFile(config), encoding: .utf8))?.components(separatedBy: "\u{0}") ?? []
    }

    func createKey() throws -> Data { P256.KeyAgreement.PrivateKey().rawRepresentation }
    private func key(_ blob: Data) throws -> P256.KeyAgreement.PrivateKey { try .init(rawRepresentation: blob) }
    func publicKey(of blob: Data) throws -> P256.KeyAgreement.PublicKey { try key(blob).publicKey }
    func worksWithoutApproval(_ blob: Data) -> Bool { unprotected }

    func unlock(_ blob: Data, reason: String) throws -> UnlockedKey {
        if let config {
            let settings = FakeSettings.read(config)
            answer = settings.answer.flatMap { KeyringError(rawValue: $0) }
            delay = settings.promptSeconds
            try (Self.prompts(config) + [reason]).joined(separator: "\u{0}").write(to: Self.promptFile(config), atomically: true, encoding: .utf8)
        }
        Thread.sleep(forTimeInterval: delay)
        if let answer { throw answer }
        return Unlocked(key: try key(blob), acceptsApproval: acceptsApproval)
    }

    struct Unlocked: UnlockedKey {
        let key: P256.KeyAgreement.PrivateKey, acceptsApproval: Bool
        func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            guard acceptsApproval else { throw CocoaError(.featureUnsupported) }
            return try key.sharedSecretFromKeyAgreement(with: other)
        }
        func close() {}
    }
}

final class FakeClock: SessionClock {
    private var time = 5000.0
    private var up = 4000.0
    func now() -> Double { time }
    func awake() -> Double { up }
    func advance(_ seconds: Double) {
        time += seconds
        up += seconds
    }
    func sleep(_ seconds: Double) { time += seconds }
}

/// What a test tells the test program to do. Read again each time it matters, so a test can change it while the program runs.
struct FakeSettings: Codable {
    var folder: String
    /// The result of the next approval prompt: the code of an error, or nil for an approval.
    var answer: String?
    var promptSeconds = 0.0
    /// What the person enters in the form. Nil cancels it.
    var form: AccountDraft?
    /// Use the real form in the terminal instead.
    var realForm = false
    var startAgain = false
    var clockOffset = 0.0
    var sleptSeconds = 0.0
    var copySeconds = 30.0
    /// A private clipboard. The tests never touch the real one.
    var clipboardName = "local.agent-keyring.test.clipboard." + UUID().uuidString
    var screenLockName = "local.agent-keyring.test." + UUID().uuidString
    init(folder: String) { self.folder = folder }

    static func read(_ config: URL) -> FakeSettings {
        try! JSONDecoder().decode(FakeSettings.self, from: Data(contentsOf: config))
    }

    static func environment(config: URL) -> AppEnvironment {
        let settings = read(config)
        let keys = FakeKeys()
        keys.config = config
        var app = AppEnvironment(
            folder: URL(fileURLWithPath: settings.folder), keys: keys,
            form: settings.realForm ? TerminalForm() : ScriptedForm(config: config),
            clock: ScriptedClock(config: config), screenLockName: settings.screenLockName, reasonToLock: { nil },
            clipboard: { NSPasteboard(name: .init(settings.clipboardName)) })
        app.backgroundArguments = ["--config", config.path]
        app.timing.noForm = 3.6
        app.timing.page = 6
        app.timing.result = 8
        app.timing.copy = settings.copySeconds
        return app
    }
}

private struct ScriptedForm: AccountForm {
    let config: URL
    var canAsk: Bool { true }
    func run(_ draft: AccountDraft, editing: Bool, save: (AccountDraft) throws -> Void) throws -> Bool {
        guard let form = FakeSettings.read(config).form else { return false }
        try save(form)
        return true
    }
    func confirmStartAgain(_ explanation: String) -> Bool { FakeSettings.read(config).startAgain }
}

private struct ScriptedClock: SessionClock {
    let config: URL
    let real = SleepProofClock()
    func now() -> Double {
        let settings = FakeSettings.read(config)
        return real.now() + settings.clockOffset + settings.sleptSeconds
    }
    func awake() -> Double { real.awake() + FakeSettings.read(config).clockOffset }
}
