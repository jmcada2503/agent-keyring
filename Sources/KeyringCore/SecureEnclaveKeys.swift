import CryptoKit
import Foundation
import LocalAuthentication

/// The only key provider in the installed program. The private half never leaves the Secure Enclave, and macOS itself
/// refuses to use it without a fingerprint from the set that existed when the key was made.
struct SecureEnclaveKeys: KeyProvider {
    static let secondsToAnswer = 60.0
    init() {}

    static func accessControl() throws -> SecAccessControl {
        guard
            let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil)
        else { throw KeyringError.fingerprintUnavailable }
        return control
    }
    static var isAvailable: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    func createKey() throws -> Data {
        guard Self.isAvailable else { throw KeyringError.fingerprintUnavailable }
        return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: Self.accessControl()).dataRepresentation
    }
    func publicKey(of blob: Data) throws -> P256.KeyAgreement.PublicKey {
        try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob).publicKey
    }

    func worksWithoutFingerprint(_ blob: Data) -> Bool {
        let silent = LAContext()
        silent.interactionNotAllowed = true
        guard
            let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: blob, authenticationContext: silent)
        else { return false }
        return (try? key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PrivateKey().publicKey)) != nil
    }
    func fingerprintSet() -> Data? {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.domainState.biometry.stateHash
    }

    func unlock(_ blob: Data, reason: String) throws -> UnlockedKey {
        let context = LAContext()
        context.localizedFallbackTitle = ""  // no "Use Password…" button
        context.localizedCancelTitle = "Refuse"
        context.touchIDAuthenticationAllowableReuseDuration = 0  // unlocking the Mac a moment ago does not count
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &problem) else {
            throw Self.translate(problem)
        }
        let done = DispatchSemaphore(value: 0)
        var approved = false
        var failure: Error?
        context.evaluateAccessControl(try Self.accessControl(), operation: .useKeyKeyExchange, localizedReason: reason) {
            approved = $0
            failure = $1
            done.signal()
        }
        if done.wait(timeout: .now() + Self.secondsToAnswer) == .timedOut {
            context.invalidate()
            throw KeyringError.noAnswer
        }
        guard approved else {
            context.invalidate()
            throw Self.translate(failure)
        }
        // From here on the approval is used up in this process; a second prompt must never appear.
        context.interactionNotAllowed = true
        return Unlocked(
            context: context,
            key: try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: context))
    }
    static func translate(_ error: Error?) -> KeyringError {
        switch (error as? LAError)?.code {
        case .userCancel, .userFallback, .authenticationFailed: .refused
        case .systemCancel, .appCancel: .noAnswer
        case .biometryLockout: .fingerprintLockedOut
        default: .fingerprintUnavailable
        }
    }
    struct Unlocked: UnlockedKey {
        let context: LAContext, key: SecureEnclave.P256.KeyAgreement.PrivateKey
        func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
            try key.sharedSecretFromKeyAgreement(with: other)
        }
        func close() { context.invalidate() }
    }
}
