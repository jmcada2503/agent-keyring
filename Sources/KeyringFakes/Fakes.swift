import CryptoKit
import Foundation
@testable import KeyringCore

/// TESTS ONLY. A software key with scripted answers. This module is not linked into the installed program.
final class FakeKeys: KeyProvider {
    var answer: KeyringError?
    var delay = 0.0
    var fingerprints = Data([1])
    var unprotected = false
    /// If set, `answer` and `delay` are read from this file for every prompt.
    var config: URL?

    func createKey() throws -> Data { P256.KeyAgreement.PrivateKey().rawRepresentation + fingerprints }
    private func key(_ blob: Data) throws -> P256.KeyAgreement.PrivateKey { try .init(rawRepresentation: blob.prefix(32)) }
    func publicKey(of blob: Data) throws -> P256.KeyAgreement.PublicKey { try key(blob).publicKey }
    func worksWithoutFingerprint(_ blob: Data) -> Bool { unprotected }
    func fingerprintSet() -> Data? { fingerprints }

    func unlock(_ blob: Data, reason: String) throws -> UnlockedKey {
        if let config {
            let settings = FakeSettings.read(config)
            answer = settings.answer.flatMap { KeyringError(rawValue: $0) }
            delay = settings.promptSeconds
        }
        Thread.sleep(forTimeInterval: delay)
        if let answer { throw answer }
        guard blob.dropFirst(32) == fingerprints else { throw CocoaError(.featureUnsupported) }
        return Unlocked(key: try key(blob))
    }

    struct Unlocked: UnlockedKey {
        let key: P256.KeyAgreement.PrivateKey
        func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            try key.sharedSecretFromKeyAgreement(with: other)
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
    /// The result of the next fingerprint prompt: the code of an error, or nil for an approval.
    var answer: String?
    var promptSeconds = 0.0
    var fingerprints: UInt8 = 1
    /// What the person enters in the form. Nil cancels it.
    var form: AccountDraft?
    /// Use the real form in the terminal instead.
    var realForm = false
    var startAgain = false
    var clockOffset = 0.0
    var sleptSeconds = 0.0
    var screenLockName = "local.agent-keyring.test." + UUID().uuidString
    init(folder: String) { self.folder = folder }

    static func read(_ config: URL) -> FakeSettings {
        try! JSONDecoder().decode(FakeSettings.self, from: Data(contentsOf: config))
    }

    static func environment(config: URL) -> AppEnvironment {
        let settings = read(config)
        let keys = FakeKeys()
        keys.fingerprints = Data([settings.fingerprints])
        keys.config = config
        var app = AppEnvironment(
            folder: URL(fileURLWithPath: settings.folder), keys: keys,
            form: settings.realForm ? TerminalForm() : ScriptedForm(config: config),
            clock: ScriptedClock(config: config), screenLockName: settings.screenLockName, reasonToLock: { nil })
        app.backgroundArguments = ["--config", config.path]
        app.timing.noForm = 3.6
        app.timing.page = 6
        app.timing.result = 8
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
