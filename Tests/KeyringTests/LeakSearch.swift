import Foundation
import Testing
@testable import KeyringCore

/// Finds known secrets in bytes: plain, in hex, in base64 and URL-encoded. Capital and small letters count as equal.
///
/// It looks for an unbroken run of letters and digits from each secret. JSON, web addresses and logs change only the characters
/// around such a run, so nothing has to be decoded first.
struct LeakSearch {
    struct Finding: CustomStringConvertible {
        let secret: String
        let encoding: String
        let near: String
        var description: String { "\(secret) as \(encoding), near: \(near)" }
    }
    private struct Needle {
        let secret: String
        let encoding: String
        let bytes: Data
    }
    private var needles: [Needle] = []
    private let codes: Set<String>

    init(_ secrets: [String: Data], codes: Set<String> = []) {
        self.codes = codes
        for (name, run) in secrets {
            add(name, "plain", run)
            addEncoded(name, run)
        }
        for code in codes { addEncoded("one-time code \(code)", Data(code.utf8)) }
    }
    private mutating func addEncoded(_ secret: String, _ run: Data) {
        add(secret, "hex", Data(run.map { String(format: "%02x", $0) }.joined().utf8))
        add(secret, "URL-encoded", Data(run.map { String(format: "%%%02x", $0) }.joined().utf8))
        for offset in 0..<3 { add(secret, "base64 at offset \(offset)", Self.base64(run, offset: offset)) }
    }
    private mutating func add(_ secret: String, _ encoding: String, _ bytes: Data) {
        needles.append(Needle(secret: secret, encoding: encoding, bytes: Self.comparable(bytes)))
    }

    func find(in data: Data) -> [Finding] {
        let whole = Self.comparable(data)
        // Wrapped base64, hex in pairs, a setup key in groups of four, and base64 in JSON, where / can be written as \/.
        let separators = Set("\t\n\r ,-:\\".utf8)
        let joined = Self.comparable(data.filter { !separators.contains($0) })
        let encoded = needles.compactMap { Self.find($0, in: whole) ?? Self.find($0, in: joined, ", in groups") }
        return encoded + codes.compactMap { Self.find(code: $0, in: String(decoding: data, as: UTF8.self)) }
    }
    private static func find(_ needle: Needle, in bytes: Data, _ note: String = "") -> Finding? {
        guard let found = bytes.range(of: needle.bytes) else { return nil }
        let near = bytes[max(0, found.lowerBound - 50)..<min(bytes.count, found.upperBound + 50)]
        return Finding(
            secret: needle.secret, encoding: needle.encoding + note,
            near: String(decoding: near, as: UTF8.self).debugDescription)
    }
    /// Six digits count only when no letter or digit touches them. The end of an encoded character, as in %22048213, is no letter.
    private static func find(code: String, in text: String) -> Finding? {
        let escaped = #"(?<=%[0-9A-Fa-f]{2}|\\[nrt]|\\u[0-9A-Fa-f]{4})"#
        let pattern = "(?:(?<![0-9A-Za-z])|\(escaped))\(code)(?![0-9A-Za-z])"
        guard let found = text.range(of: pattern, options: .regularExpression) else { return nil }
        let near = text[..<found.upperBound].suffix(56) + text[found.upperBound...].prefix(50)
        return Finding(secret: "one-time code \(code)", encoding: "digits", near: String(near).debugDescription)
    }

    /// Small letters only, and the two special characters of URL-safe base64 as in standard base64.
    private static func comparable(_ data: Data) -> Data {
        Data(
            data.map { byte in
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte + 32
                case UInt8(ascii: "-"): UInt8(ascii: "+")
                case UInt8(ascii: "_"): UInt8(ascii: "/")
                default: byte
                }
            })
    }
    /// The characters of the base64 text that do not depend on the bytes before and after. Base64 works on groups of three bytes;
    /// `offset` is the place in such a group where the secret starts.
    private static func base64(_ data: Data, offset: Int) -> Data {
        let text = [UInt8]((Data(count: offset) + data).base64EncodedData())
        let start = [0, 2, 3][offset]
        let end = (offset + data.count) * 8 / 6
        return Data(text[start..<end])
    }
}

/// The secrets of the leak test.
enum Known {
    struct Secret {
        let name: String
        let value: Data
        /// The unbroken run of letters and digits that is searched for.
        let run: Data
        init(_ name: String, _ value: String, run: String) {
            self.name = name
            self.value = Data(value.utf8)
            self.run = Data(run.utf8)
        }
        init(_ name: String, raw: Data) {
            self.name = name
            value = raw
            run = raw
        }
    }
    static let wrongPasswordStart = "Wr0ngPz9KxT"
    static let wrongPassword = wrongPasswordStart + "/ö\"q& 7+"
    static let newPasswordStart = "Ch4ngedVx2Hq"
    static let newPassword = newPasswordStart + "/é\"k& 5+"
    static let newUsernameStart = "yarafinch83"
    static let newUsername = newUsernameStart + "+new@example.test"
    static let wrongKey = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    static func raw(_ key: String) -> Data { try! SetupKey(key).raw.data }

    static let secrets = [
        Secret("password", Fake.password, run: Fake.passwordStart),
        Secret("username", Fake.username, run: Fake.usernameStart),
        Secret("setup key", Fake.setupKey, run: Fake.setupKey),
        Secret("setup key bytes", raw: raw(Fake.setupKey)),
        Secret("wrong password", wrongPassword, run: wrongPasswordStart),
        Secret("wrong setup key", wrongKey, run: wrongKey),
        Secret("wrong setup key bytes", raw: raw(wrongKey)),
        Secret("changed password", newPassword, run: newPasswordStart),
        Secret("changed username", newUsername, run: newUsernameStart),
    ]
    static let pageTexts = [
        Secret("page heading", "<h1>\(PageText.heading)</h1>", run: PageText.heading),
        Secret("page greeting", "<h1>\(PageText.greeting)</h1>", run: PageText.greeting),
        Secret("page error", "\(PageText.error). Try again.", run: PageText.error),
        Secret("page address", "/home?token=\(PageText.token)#frag", run: PageText.token),
    ]
    static func search(codes: Set<String> = []) -> LeakSearch { search(for: secrets, codes: codes) }
    static let pageSearch = search(for: pageTexts)
    private static func search(for secrets: [Secret], codes: Set<String> = []) -> LeakSearch {
        LeakSearch(Dictionary(uniqueKeysWithValues: secrets.map { ($0.name, $0.run) }), codes: codes)
    }
}

/// Proof that the search can fail: every secret is hidden in ordinary text in every encoding, and must be found.
@Suite struct LeakSearchFinds {
    private func finds(_ name: String, _ encoding: String, _ planted: Data, codes: Set<String> = []) -> Bool {
        let text = Data("2026-12-31 task <A1B2> finished {\"ok\":true,\"x\":\"".utf8) + planted + Data("\",\"n\":3}\n".utf8)
        let found = Known.search(codes: codes).find(in: text) + Known.pageSearch.find(in: text)
        return found.contains { $0.secret == name && $0.encoding.hasPrefix(encoding) }
    }
    private func finds(_ name: String, _ encoding: String, _ planted: String, codes: Set<String> = []) -> Bool {
        finds(name, encoding, Data(planted.utf8), codes: codes)
    }
    private static let all = Known.secrets + Known.pageTexts
    private static let texts = all.filter { !$0.name.hasSuffix("bytes") }

    @Test(arguments: all.indices) func plainAndHex(index: Int) {
        let secret = Self.all[index]
        #expect(finds(secret.name, "plain", secret.value))
        for format in ["%02x", "%02X"] {
            let bytes = secret.value.map { String(format: format, $0) }
            #expect(finds(secret.name, "hex", bytes.joined()))
            #expect(finds(secret.name, "hex, in groups", bytes.joined(separator: " ")))
        }
    }

    @Test(arguments: all.indices) func base64AtEveryAlignment(index: Int) {
        let secret = Self.all[index]
        for before in 0..<6 {
            for after in 0..<3 {
                let data = Data("abcdef".utf8.prefix(before)) + secret.value + Data("xyz".utf8.prefix(after))
                let standard = data.base64EncodedString()
                let urlSafe = standard.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
                let inJSON = standard.replacingOccurrences(of: "/", with: "\\/")
                for text in [standard, urlSafe, inJSON] { #expect(finds(secret.name, "base64", text), "\(text)") }
            }
        }
        let long = Data("text before the secret, to break a line in it: ".utf8) + secret.value
        #expect(finds(secret.name, "base64", long.base64EncodedData(options: .lineLength64Characters)))
    }

    @Test(arguments: all.indices) func urlEncodedInFull(index: Int) {
        let secret = Self.all[index]
        for format in ["%%%02x", "%%%02X"] {
            let text = secret.value.map { String(format: format, $0) }.joined()
            #expect(finds(secret.name, "URL-encoded", text), "\(text)")
        }
    }

    /// Encodings that change only the special characters.
    @Test(arguments: texts.indices) func addressesAndJSON(index: Int) throws {
        let secret = Self.texts[index]
        let text = String(decoding: secret.value, as: UTF8.self)
        for allowed in [CharacterSet.alphanumerics, .urlQueryAllowed, .urlPathAllowed, .urlHostAllowed, .urlUserAllowed] {
            let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed)!
            #expect(finds(secret.name, "plain", encoded), "\(encoded)")
            #expect(finds(secret.name, "plain", encoded.replacingOccurrences(of: "%20", with: "+")), "\(encoded)")
        }
        let json = String(decoding: try JSONEncoder().encode([text]), as: UTF8.self)
        let nested = String(decoding: try JSONEncoder().encode([json]), as: UTF8.self)
        for encoded in [json, nested, text.uppercased(), text.lowercased()] {
            #expect(finds(secret.name, "plain", encoded), "\(encoded)")
        }
    }

    @Test func aSetupKeyInGroups() {
        #expect(finds("setup key", "plain, in groups", "mfrg gzdf mztw q2lk nnwg 23tp obyx e43u"))
        #expect(finds("setup key", "plain", "otpauth://totp/x?secret=\(Fake.setupKey)&digits=6"))
    }

    @Test func codesOnlyWhenTheyStandAlone() {
        let code = "048213"
        func found(_ encoding: String, _ text: String) -> Bool {
            finds("one-time code \(code)", encoding, text, codes: [code])
        }
        for text in ["048213", "code=048213&x", ":048213}", "%22048213%22", "\\n048213\\n", "\\u0022048213\\u0022"] {
            #expect(found("digits", text), "\(text)")
        }
        for text in ["1048213", "0482137", "a048213", "048213a", "048214"] { #expect(!found("", text), "\(text)") }
        #expect(found("hex", "303438323133"))
        #expect(found("URL-encoded", "%30%34%38%32%31%33"))
        for before in ["", "a", "ab"] {
            #expect(found("base64", Data("\(before)048213 ".utf8).base64EncodedString()), "\(before)")
        }
    }

    @Test func nothingInCleanText() {
        let text = Data((Help.main + KeyringError.allCases.map(\.message).joined()).utf8)
        #expect(Known.search(codes: ["048213"]).find(in: text).isEmpty)
        #expect(Known.pageSearch.find(in: text).isEmpty)
    }
}
