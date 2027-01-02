import CryptoKit
import Foundation

enum TOTP {
    static let period = 30.0, margin = 5.0
    static func counter(at time: Double) -> UInt64 { UInt64(max(0, time) / period) }
    /// Until the code of this moment expires.
    static func secondsLeft(at time: Double) -> Double { Double(counter(at: time) + 1) * period - time }
}

/// The authenticator setup key: standard TOTP only (RFC 6238, SHA-1, 6 digits, 30 seconds).
struct SetupKey {
    let raw: SecretBytes
    init(raw: SecretBytes) { self.raw = raw }

    /// Accepts the base32 key as sites show it (spaces, dashes, lower case) or a whole `otpauth://totp/` address.
    init(_ text: String) throws {
        var key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("otpauth:") {
            guard let parts = URLComponents(string: key), parts.host?.lowercased() == "totp" else {
                throw KeyringError.badSetupKey
            }
            func value(_ name: String) -> String? { parts.queryItems?.first { $0.name.lowercased() == name }?.value }
            guard let secret = value("secret"), (value("digits") ?? "6") == "6", (value("period") ?? "30") == "30",
                (value("algorithm") ?? "SHA1").uppercased().replacingOccurrences(of: "-", with: "") == "SHA1"
            else { throw KeyringError.badSetupKey }
            key = secret
        }
        var bytes: [UInt8] = []
        var bits = 0
        var value: UInt32 = 0
        for c in key.uppercased().unicodeScalars where c != " " && c != "-" && c != "=" {
            let digit: UInt32
            switch c.value {
            case 65...90: digit = c.value - 65
            case 50...55: digit = c.value - 50 + 26
            default: throw KeyringError.badSetupKey
            }
            value = (value << 5) | digit
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((value >> UInt32(bits)) & 0xff))
                value &= (1 << UInt32(bits)) - 1
            }
        }
        guard bytes.count >= 5 else { throw KeyringError.badSetupKey }
        raw = SecretBytes(bytes: bytes)
        for i in bytes.indices { bytes[i] = 0 }
    }

    func code(counter: UInt64) -> String {
        let message = withUnsafeBytes(of: counter.bigEndian) { Data($0) }
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: raw.data)))
        let at = Int(mac[19] & 15)
        let number =
            (UInt32(mac[at] & 0x7f) << 24 | UInt32(mac[at + 1]) << 16 | UInt32(mac[at + 2]) << 8 | UInt32(mac[at + 3]))
            % 1_000_000
        return String(format: "%06u", number)
    }
}

/// Remembers the last 30-second step used for each account, so that no code is sent twice. The file holds only step numbers.
final class CodeLedger {
    enum Answer: Equatable { case use(counter: UInt64), wait(seconds: Double), clockMovedBack }
    private let file: URL
    init(file: URL) { self.file = file }

    /// Records the step as used before the code is typed, so a crash cannot lead to a repeat.
    func reserve(label: String, now: Double) throws -> Answer {
        let current = TOTP.counter(at: now)
        let secondsLeft = TOTP.secondsLeft(at: now)
        var used = (try? JSONDecoder().decode([String: UInt64].self, from: PrivateFile.read(file))) ?? [:]
        let last = used[label] ?? 0
        if last > current { return .clockMovedBack }
        if last == current || secondsLeft < TOTP.margin { return .wait(seconds: secondsLeft) }
        used[label] = current
        try PrivateFile.write(JSONEncoder().encode(used), to: file)
        return .use(counter: current)
    }
    /// Waits for a code that was not used yet and that stays valid for a moment.
    func nextCode(for account: Account, in session: Session) async throws -> String {
        guard let key = account.setupKey else { throw KeyringError.codeNeeded }
        while true {
            guard session.isUnlocked else { throw KeyringError.locked }
            switch try reserve(label: account.label, now: Date().timeIntervalSince1970) {
            case .use(let counter): return key.code(counter: counter)
            case .wait(let seconds): try await Task.sleep(for: .seconds(min(seconds + 0.05, 1)))
            case .clockMovedBack: throw KeyringError.clockMovedBack
            }
        }
    }
}
