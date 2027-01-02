import Foundation

/// The text in the approval prompt. macOS puts: "agent-keyring" is trying to … in front of it and a full stop after it.
/// What the person approves comes first, because macOS cuts off the end of a very long text. Everything that others wrote is in
/// quotation marks. Each line ends like a sentence, so the text still reads well if macOS does not show the line breaks.
enum Prompt {
    static func request(program: String, reason: String, minutes: Int) -> String {
        let said = plain(reason)
        let time = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        return text("let agents use ALL your saved test accounts for \(time)", program: program)
            + ".\n\n" + (said.isEmpty ? "The agent gave no reason" : "The agent wrote:\n“\(said)”")
    }
    static func account(_ verb: String, _ label: String, forApp: Bool = false, program: String) -> String {
        text("\(verb) \(forApp ? appAccount(label) : "the test account “\(name(label))”")", program: program)
    }
    /// What the person must know about an account without a sign-in page. The label comes last, because others may have chosen it.
    static func appAccount(_ label: String) -> String {
        "an app account. Agents can copy and read its username, password and codes. Label: “\(name(label))”"
    }
    /// A second limit, because one visible letter can consist of many parts.
    private static func name(_ label: String) -> String { String(plain(label).unicodeScalars.prefix(160)) }
    private static func text(_ action: String, program: String) -> String {
        "\(action).\nAsked by “\(plain(program))”"
    }
    /// Keeps letters, digits, spaces and simple punctuation, so that it is hard to imitate the end of a quotation.
    /// The patterns look at single code points: one Swift `Character` can hide a quotation mark behind a letter.
    static func plain(_ text: String) -> String {
        let rules = [
            (#"[^\p{L}\p{Mn}\p{Mc}\p{N}\s.,:;!?'’()/\-_+&@#%=…]|\p{DI}"#, ""),  // all the rest, and what is invisible
            (#"[\u02B0-\u02FFꞋꞌߴߵ]"#, ""),  // letters that look like an apostrophe or a quotation mark
            (#"(?<![\p{L}\p{M}])\p{M}+"#, ""),  // accents without a letter
            ("['’]{2,}", "’"),  // two apostrophes look like a quotation mark
            (#"(\p{M}{6})\p{M}+"#, "$1"),  // a pile of accents would cover the lines above
        ]
        let kept = rules.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
        return CleanText.clean(kept, limit: 120)
    }
}

/// One approval prompt at a time for this macOS user, with a pause after a refusal. Used by every command that asks.
enum PromptGate {
    static func ask(_ app: AppEnvironment, _ vault: Vault, _ refusals: RefusalLimit, reason: String) throws -> OpenVault {
        guard let turn = ProcessLock(app.file("prompt.lock")) else { throw KeyringError.promptOpen }
        defer { turn.release() }
        guard refusals.secondsToWait == 0 else { throw KeyringError.waitAfterRefusal }
        do { return try vault.unlock(reason: reason) } catch let error as KeyringError {
            if [.refused, .noAnswer].contains(error) { refusals.refused() }
            throw error
        }
    }
}

/// After a refusal, the next prompt has to wait one minute.
final class RefusalLimit {
    static let pause = 60.0
    private let file: URL
    private let now: () -> Double

    init(file: URL, now: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.file = file
        self.now = now
    }

    var secondsToWait: Int {
        guard let data = try? PrivateFile.read(file), let refusedAt = Double(String(decoding: data, as: UTF8.self)) else {
            return 0
        }
        let left = refusedAt + Self.pause - now()
        return (0...Self.pause).contains(left) ? Int(left.rounded(.up)) : 0
    }

    func refused() { try? PrivateFile.write(Data("\(now())".utf8), to: file) }
}
