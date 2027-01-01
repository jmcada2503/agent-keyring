import CryptoKit
import Foundation
import LocalAuthentication

/// The only key provider in the installed program. The private half never leaves the Secure Enclave, and macOS itself
/// refuses to use it until the person gives a fingerprint or the password of this Mac.
struct SecureEnclaveKeys: KeyProvider {
    static let secondsToAnswer = 60.0
    init() {}

    static func accessControl() throws -> SecAccessControl {
        guard
            let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
        else { throw KeyringError.approvalUnavailable }
        return control
    }
    static var isAvailable: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func createKey() throws -> Data {
        guard Self.isAvailable else { throw KeyringError.approvalUnavailable }
        return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: Self.accessControl()).dataRepresentation
    }
    func publicKey(of blob: Data) throws -> P256.KeyAgreement.PublicKey {
        try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob).publicKey
    }

    func worksWithoutApproval(_ blob: Data) -> Bool {
        let silent = LAContext()
        silent.interactionNotAllowed = true
        guard
            let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: blob, authenticationContext: silent)
        else { return false }
        return (try? key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PrivateKey().publicKey)) != nil
    }

    func unlock(_ blob: Data, reason: String) throws -> UnlockedKey {
        let context = LAContext()
        context.localizedCancelTitle = "Refuse"
        context.touchIDAuthenticationAllowableReuseDuration = 0  // unlocking the Mac a moment ago does not count
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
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
        default: .approvalUnavailable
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
