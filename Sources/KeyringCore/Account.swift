import Foundation

struct Account {
    let label: String
    /// Empty for an account of an app. Only such an account can be copied.
    let signInURL: String
    /// Nil for an account of an app.
    let origin: Origin?
    var username: String
    let password: SecretBytes
    /// Nil when the site never asks for a code.
    let setupKey: SetupKey?
    /// Where the one-time code goes, if the page does not mark the field itself.
    let codeSelector: String?

    init(
        label: String, signInURL: String, username: String, password: SecretBytes, setupKey: SetupKey?, codeSelector: String?
    ) throws {
        guard Label.isValid(label) else { throw KeyringError.badLabel }
        guard !username.isEmpty, !password.isEmpty, username.utf8.count <= 1000, password.count <= 1000 else {
            throw KeyringError.badAccount
        }
        self.label = label
        self.signInURL = signInURL
        origin = try Self.origin(of: signInURL)
        self.username = username
        self.password = password
        self.setupKey = setupKey
        self.codeSelector = codeSelector?.isEmpty == true ? nil : codeSelector
    }
    static func origin(of signInURL: String) throws -> Origin? {
        signInURL.isEmpty ? nil : try Origin(signInPage: signInURL)
    }
    func wipe() {
        password.wipe()
        setupKey?.raw.wipe()
    }

    // A small length-prefixed format instead of JSON, so that the password never has to pass through a String on the way out of storage.
    func packed() -> Data {
        var out = Data([1])
        for field in [
            Data(signInURL.utf8), Data(username.utf8), password.data, setupKey?.raw.data ?? Data(),
            Data((codeSelector ?? "").utf8),
        ] {
            withUnsafeBytes(of: UInt32(field.count).bigEndian) { out.append(contentsOf: $0) }
            out.append(field)
        }
        return out
    }
    init(label: String, packed: Data) throws {
        let bytes = [UInt8](packed)
        var at = 1
        var fields: [ArraySlice<UInt8>] = []
        guard bytes.first == 1 else { throw KeyringError.damagedAccount }
        while at < bytes.count {
            guard at + 4 <= bytes.count else { throw KeyringError.damagedAccount }
            let size = bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            at += 4
            guard at + size <= bytes.count else { throw KeyringError.damagedAccount }
            fields.append(bytes[at..<at + size])
            at += size
        }
        guard fields.count == 5 else { throw KeyringError.damagedAccount }
        func text(_ i: Int) -> String { String(decoding: fields[i], as: UTF8.self) }
        try self.init(
            label: label, signInURL: text(0), username: text(1), password: SecretBytes(bytes: fields[2]),
            setupKey: fields[3].isEmpty ? nil : SetupKey(raw: SecretBytes(bytes: fields[3])),
            codeSelector: text(4))
    }
}

enum Label {
    static func isValid(_ s: String) -> Bool {
        (1...80).contains(s.count) && s == CleanText.clean(s, limit: 80) && !s.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
