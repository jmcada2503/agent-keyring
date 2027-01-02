/// What the person typed. The username, password and setup key are empty when they should stay as they are.
struct AccountDraft: Codable {
    var label = "", signInURL = "", username = "", password = "", setupKey = "", codeSelector = ""
}

protocol AccountForm {
    /// False if there is no terminal where a person can type.
    var canAsk: Bool { get }
    /// Calls `save` when the person chooses Save and shows its error, until it succeeds. False if the person cancels.
    func run(_ draft: AccountDraft, editing: Bool, save: (AccountDraft) throws -> Void) throws -> Bool
    func confirmStartAgain(_ explanation: String) -> Bool
}
