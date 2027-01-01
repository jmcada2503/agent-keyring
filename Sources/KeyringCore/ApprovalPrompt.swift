import Foundation

/// The text in the approval prompt. Part of it was written by an agent.
/// macOS puts: "agent-keyring" is trying to … in front of it and a full stop after it, and cuts off the end of a very long
/// text. So what the person approves comes first, and the agent's message last.
enum Prompt {
    static func request(program: String, reason: String, minutes: Int) -> String {
        let said = plain(reason)
        return text("let agents sign in with ALL your saved test accounts for \(minutes) minutes", program: program)
            + "\n\nThe agent wrote:\n“\(said.isEmpty ? "no reason given" : said)”"
    }
    static func text(_ action: String, program: String) -> String {
        "\(action).\nAsked by: \(plain(program))"
    }
    /// Keeps letters, digits, spaces and simple punctuation, so that no text can look like the end of a quotation.
    /// Leaves out letters with a pile of accents, because those are drawn over the lines above.
    static func plain(_ text: String) -> String {
        CleanText.clean(text, limit: 120).filter {
            ($0.isLetter || $0.isNumber || " .,:;!?'’()/-_+&@#%=…".contains($0)) && $0.unicodeScalars.count <= 4
        }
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
