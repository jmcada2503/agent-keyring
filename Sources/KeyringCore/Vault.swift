import CryptoKit
import Foundation

/// Where the key lives. The installed program has exactly one provider, the Secure Enclave; the tests bring their own.
protocol KeyProvider {
    func createKey() throws -> Data
    func publicKey(of blob: Data) throws -> P256.KeyAgreement.PublicKey
    /// True if the key can be used with no person present. Such a key is never accepted.
    func worksWithoutApproval(_ blob: Data) -> Bool
    /// Asks the person once. Throws a KeyringError if they do not approve.
    func unlock(_ blob: Data, reason: String) throws -> UnlockedKey
}
protocol UnlockedKey {
    func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret
    /// Gives the approval back, so that this process cannot use the key again.
    func close()
}

/// The key after an approval, together with the proof that only the holder of the private half can compute.
struct OpenVault {
    let key: UnlockedKey, publicKey: P256.KeyAgreement.PublicKey, ownerProof: SharedSecret
    func close() { key.close() }
}

/// One saved account as it lies on disk. Only the label is readable.
struct Record: Codable {
    let id: String, label: String, ephemeral: Data, sealed: Data

    private static func key(_ toKey: SharedSecret, _ ownerProof: SharedSecret, ephemeral: Data) -> SymmetricKey {
        // The first secret comes from a fresh key for each save. The second needs the Enclave's private half even when saving,
        // so a program that knows only the half cannot make a record this tool would accept.
        var input = toKey.withUnsafeBytes { Data($0) } + ownerProof.withUnsafeBytes { Data($0) }
        defer { input.resetBytes(in: 0..<input.count) }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: input), salt: ephemeral, info: Data("agent-keyring account v1".utf8),
            outputByteCount: 32)
    }
    private static func bound(_ id: String, _ label: String) -> Data { Data("v1\u{0}\(id)\u{0}\(label)".utf8) }

    static func seal(
        _ account: Account, id: String, ephemeral: P256.KeyAgreement.PrivateKey, toKey: SharedSecret,
        ownerProof: SharedSecret
    ) throws -> Record {
        let half = ephemeral.publicKey.x963Representation
        var plain = account.packed()
        defer { plain.resetBytes(in: 0..<plain.count) }
        let box = try AES.GCM.seal(
            plain, using: key(toKey, ownerProof, ephemeral: half), authenticating: bound(id, account.label))
        return Record(id: id, label: account.label, ephemeral: half, sealed: box.combined!)
    }
    func open(with vault: OpenVault) throws -> Account {
        do {
            let toKey = try vault.key.agree(with: P256.KeyAgreement.PublicKey(x963Representation: ephemeral))
            var plain = try AES.GCM.open(
                AES.GCM.SealedBox(combined: sealed), using: Self.key(toKey, vault.ownerProof, ephemeral: ephemeral),
                authenticating: Self.bound(id, label))
            defer { plain.resetBytes(in: 0..<plain.count) }
            return try Account(label: label, packed: plain)
        } catch { throw KeyringError.damagedAccount }
    }
}

final class Vault {
    let folder: URL
    let keys: KeyProvider
    init(folder: URL, keys: KeyProvider) {
        self.folder = folder
        self.keys = keys
    }

    private var keyFile: URL { folder.appendingPathComponent("key") }
    private var accounts: URL { folder.appendingPathComponent("accounts") }

    func prepareFolders() throws {
        try PrivateFile.prepareFolder(folder)
        try PrivateFile.prepareFolder(accounts)
    }
    func keyBlob() throws -> Data { try PrivateFile.read(keyFile) }

    /// Prepares the folder. With no saved accounts there is nothing to lose, so a new key replaces whatever lies there.
    func start() throws {
        try prepareFolders()
        if try recordFiles().isEmpty { try PrivateFile.write(keys.createKey(), to: keyFile) }
    }
    /// Why the saved accounts can no longer be used, if that is so.
    func reasonToStartAgain() -> KeyringError? {
        guard let blob = try? keyBlob(), (try? keys.publicKey(of: blob)) != nil else { return .damagedAccount }
        if keys.worksWithoutApproval(blob) { return .unprotectedKey }
        return (try? labels()) == nil ? .damagedAccount : nil
    }
    /// Deletes accounts that can no longer be opened, and makes a new key.
    func startAgain() throws {
        try prepareFolders()
        for file in try recordFiles() where unlink(file.path) != 0 { throw KeyringError.storage }
        try PrivateFile.write(keys.createKey(), to: keyFile)
    }

    func unlock(reason: String) throws -> OpenVault {
        try prepareFolders()
        guard let blob = try? keyBlob() else { throw KeyringError.noAccounts }
        guard !keys.worksWithoutApproval(blob) else { throw KeyringError.unprotectedKey }
        do {
            let publicKey = try keys.publicKey(of: blob)
            let key = try keys.unlock(blob, reason: reason)
            // An old key after the Mac password, or a key that can never be used again. This does not show which one.
            guard let ownerProof = try? key.agree(with: publicKey) else { throw KeyringError.keyRefused }
            return OpenVault(key: key, publicKey: publicKey, ownerProof: ownerProof)
        } catch { throw error as? KeyringError ?? .damagedAccount }
    }

    func recordFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: accounts.path) else { return [] }
        // A folder that cannot be read must never look like an empty one: `start` would replace the key.
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: accounts.path) else {
            throw KeyringError.storage
        }
        return names.filter { $0.hasSuffix(".json") }.sorted().map { accounts.appendingPathComponent($0) }
    }
    private func records() throws -> [(file: URL, record: Record)] {
        try recordFiles().map { file in
            guard let record = try? JSONDecoder().decode(Record.self, from: PrivateFile.read(file)) else {
                throw KeyringError.damagedAccount
            }
            return (file, record)
        }
    }
    func labels() throws -> [String] { try records().map { CleanText.clean($0.record.label, limit: 80) }.sorted() }

    /// All or nothing: one damaged or foreign record means that somebody touched the folder.
    func openAll(with vault: OpenVault) throws -> [Account] {
        let accounts = try records().map { try $0.record.open(with: vault) }
        guard Set(accounts.map(\.label)).count == accounts.count else { throw KeyringError.damagedAccount }
        return accounts
    }
    func open(_ label: String, with vault: OpenVault) throws -> Account {
        guard let found = try records().first(where: { $0.record.label == label }) else { throw KeyringError.unknownLabel }
        return try found.record.open(with: vault)
    }
    func save(_ account: Account, with vault: OpenVault) throws {
        let id = try records().first { $0.record.label == account.label }?.record.id ?? UUID().uuidString
        let ephemeral = P256.KeyAgreement.PrivateKey()
        try write(
            Record.seal(
                account, id: id, ephemeral: ephemeral, toKey: ephemeral.sharedSecretFromKeyAgreement(with: vault.publicKey),
                ownerProof: vault.ownerProof))
    }
    func write(_ record: Record) throws {
        guard UUID(uuidString: record.id) != nil else { throw KeyringError.damagedAccount }
        try PrivateFile.write(JSONEncoder().encode(record), to: accounts.appendingPathComponent(record.id + ".json"))
    }
    func remove(_ label: String) throws {
        let files = try recordFiles().filter {
            (try? JSONDecoder().decode(Record.self, from: PrivateFile.read($0)))?.label == label
        }
        guard !files.isEmpty else { throw KeyringError.unknownLabel }
        for file in files where unlink(file.path) != 0 { throw KeyringError.storage }
    }
}
