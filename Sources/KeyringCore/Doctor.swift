import Foundation
import Security

struct Doctor {
    let app: AppEnvironment, vault: Vault
    struct Check { let name: String, ok: Bool, detail: String }

    static func signature() -> (hardened: Bool, debuggable: Bool) {
        var code: SecCode?
        var fixed: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
            SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let values = info as? [String: Any]
        else { return (false, true) }
        let flags = (values[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let rights = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        return (flags & 0x10000 != 0, rights?["com.apple.security.get-task-allow"] as? Bool ?? false)
    }
    /// The program and every folder above it must belong to root, or another program could replace it.
    static func replaceable(_ path: String) -> Bool {
        var at = URL(fileURLWithPath: path)
        while true {
            var info = stat()
            guard lstat(at.path, &info) == 0, info.st_uid == 0, info.st_mode & 0o022 == 0 else { return true }
            if at.path == "/" { return false }
            at.deleteLastPathComponent()
        }
    }

    private func check(_ name: String, _ ok: Bool, good: String, bad: String) -> Check {
        Check(name: name, ok: ok, detail: ok ? good : bad)
    }

    private func checks() -> [Check] {
        let blob = try? vault.keyBlob()
        let labels = try? vault.labels()
        let signature = Self.signature()
        var info = stat()
        let hasFolder = lstat(app.folder.path, &info) == 0
        let isPrivate = info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o777 == 0o700
        return [
            check(
                "Touch ID and Secure Enclave", SecureEnclaveKeys.isAvailable, good: "available",
                bad: KeyringError.fingerprintUnavailable.message),
            check(
                "Key", blob.map { !app.keys.worksWithoutFingerprint($0) } ?? true,
                good: blob == nil ? "none yet; the first add makes one" : "refuses to work without a fingerprint",
                bad: KeyringError.unprotectedKey.message),
            check(
                "Fingerprints", !vault.fingerprintsChanged(), good: "unchanged since the key was made",
                bad: KeyringError.fingerprintsChanged.message),
            check(
                "Storage folder", !hasFolder || isPrivate, good: hasFolder ? "private" : "not made yet",
                bad: KeyringError.unsafeFolder.message),
            check(
                "Accounts", labels != nil, good: "\(labels?.count ?? 0) saved", bad: KeyringError.damagedAccount.message),
            check(
                "Signature", signature.hardened && !signature.debuggable, good: "hardened runtime, no debugging",
                bad: "not hardened: other programs could read its memory. Build it with scripts/build.sh"),
            check(
                "Installed safely", !(Hardening.ownPath().map(Self.replaceable) ?? true),
                good: "only an administrator can replace it",
                bad: "other programs of yours could replace this copy. Install it as root in /usr/local/bin (see the README)"
            ),
        ]
    }

    func run(json: Bool) -> Int32 {
        let all = checks()
        let good = all.allSatisfy(\.ok)
        let text = all.map { "\($0.ok ? "ok     " : "PROBLEM")  \($0.name): \($0.detail)" }.joined(separator: "\n")
        let values = all.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] as [String: Any] }
        Output.answer(["ok": good, "checks": values], text: text, json: json)
        return good ? 0 : 11
    }
}
