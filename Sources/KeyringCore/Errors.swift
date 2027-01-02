import Foundation

/// Everything that can go wrong. No case can carry a secret, a username or text from a web page.
enum KeyringError: String, Error, Equatable, CaseIterable {
    case usage, terminalNeeded = "terminal_needed", locked, refused, noAnswer = "no_answer", waitAfterRefusal =
        "wait_after_refusal", promptOpen = "prompt_open"
    case approvalUnavailable = "approval_unavailable", keyRefused = "key_refused"
    case unprotectedKey = "unprotected_key", noAccounts = "no_accounts"
    case unknownLabel = "unknown_label", tooManyFailures = "too_many_failures"
    case badLabel = "bad_label", labelTaken = "label_taken", badSignInPage = "bad_sign_in_page", badSetupKey =
        "bad_setup_key", badAccount =
        "bad_account", secretsNeededAgain = "secrets_needed_again"
    case websiteAccount = "website_account", appAccount = "app_account"
    case damagedAccount = "damaged_account", unsafeFolder = "unsafe_folder", storage
    case browserUnreachable = "browser_unreachable", wrongSite = "wrong_site", noForm = "no_form", ambiguousForm =
        "ambiguous_form"
    case pageNotReady = "page_not_ready", pageRefusedInput = "page_refused_input", pageChanged = "page_changed", unsafeForm =
        "unsafe_form"
    case rejectedPassword = "rejected_password", rejectedCode = "rejected_code", noCodeStep = "no_code_step", codeNeeded =
        "code_needed"
    case unclear, clockMovedBack = "clock_moved_back", cancelled, sessionUnavailable = "session_unavailable", internalError =
        "internal_error"

    var message: String {
        switch self {
        case .usage: "The command was not understood. Run agent-keyring --help."
        case .terminalNeeded: "The person must run this command in a terminal. Agents cannot use it."
        case .locked: "Locked. Run: agent-keyring request --reason \"why you need to sign in\""
        case .refused: "The person refused the request. Do not ask again unless they tell you to."
        case .noAnswer: "Nobody answered the approval prompt."
        case .waitAfterRefusal: "The last request was refused or not answered. Wait before asking again."
        case .promptOpen: "Another approval prompt is already open. Wait for its answer."
        case .approvalUnavailable:
            "macOS cannot ask the person now. Is the screen locked, or does this Mac have no password?"
        case .keyRefused:
            "The saved key did not accept this approval. The accounts were not changed. Try again with your fingerprint: older keys accept nothing else. If that fails too, the key can no longer be used (the fingerprints changed, or the key file is damaged), and the accounts cannot be opened. Then the person can start again: delete the file “key” in ~/Library/Application Support/agent-keyring and run agent-keyring add, which offers it."
        case .unprotectedKey:
            "The key file works without an approval, so another program may have replaced it. Nothing was opened or saved. Run agent-keyring add to start again."
        case .noAccounts: "No accounts are saved yet. The person must run: agent-keyring add"
        case .unknownLabel: "There is no account with that label. Run: agent-keyring list"
        case .tooManyFailures:
            "Two sign-ins failed in a row for this account. It stays blocked until the tool is locked and unlocked again, so that the site does not lock the account."
        case .badLabel: "Use a label of 1 to 80 ordinary characters."
        case .labelTaken: "There is already an account with that label. Change it with agent-keyring edit."
        case .badSignInPage:
            "Use a full https:// address (http:// only for localhost), with no username in it. Write international names in their xn-- form."
        case .badSetupKey:
            "That is not a setup key this tool can use. It needs the base32 key or otpauth:// address of a normal 6-digit, 30-second code."
        case .badAccount: "The username and password must be filled in."
        case .secretsNeededAgain:
            "To change or remove the site, enter the username, the password and the setup key again. To change the code field, enter the setup key again."
        case .websiteAccount:
            "This account is for a website, so it is never copied. Sign in with agent-keyring login."
        case .appAccount: "This account is for an app and has no sign-in page. Use agent-keyring copy."
        case .damagedAccount:
            "A saved account was changed outside this tool or is damaged. Nothing was opened. Remove it with agent-keyring remove. If that does not work, agent-keyring add offers to start again."
        case .unsafeFolder: "The storage folder is a link or belongs to someone else. Nothing was opened."
        case .storage: "The storage folder could not be read or written."
        case .browserUnreachable:
            "No Chromium browser with remote debugging answered on 127.0.0.1 at that port. Start one with --remote-debugging-port, or pass --port."
        case .wrongSite: "The page is not on the site saved with this account. Nothing was typed."
        case .noForm: "The page showed no sign-in form. The browser may already be signed in, or the form is inside a frame."
        case .ambiguousForm:
            "The tool cannot tell which field or button to use, so nothing was typed. If only the code field is unclear, the person can name it with agent-keyring edit."
        case .pageNotReady: "The page did not become ready in time. Nothing was sent."
        case .pageRefusedInput: "The form did not accept the typed text. The fields were cleared and nothing was sent."
        case .pageChanged: "The page changed while typing. The fields were cleared and nothing was sent."
        case .unsafeForm:
            "The form would have put the password in the address or sent it to another site. It was stopped and the fields were cleared."
        case .rejectedPassword:
            "The site showed an error after the username and password. They may be wrong, the account may be locked, or the site may have a problem."
        case .rejectedCode: "The site did not accept the one-time code."
        case .noCodeStep: "The username and password were sent, but the page did not ask for a code in time."
        case .codeNeeded: "A one-time code is needed, but no setup key is saved with this account."
        case .unclear: "Everything was sent, but the page did not show a clear result in time."
        case .clockMovedBack:
            "The clock of this Mac moved back, so the next code could be one that was already used. Try again later."
        case .cancelled: "Cancelled. Nothing was changed."
        case .sessionUnavailable: "The background process stopped or did not answer. The tool is locked."
        case .internalError: "Something went wrong inside the tool."
        }
    }

    /// Exit codes, as listed in --help.
    var exitCode: Int32 {
        switch self {
        case .usage, .terminalNeeded, .badLabel, .labelTaken, .badSignInPage, .badSetupKey, .badAccount, .secretsNeededAgain,
            .websiteAccount, .appAccount:
            2
        case .locked: 3
        case .refused, .noAnswer, .cancelled: 4
        case .waitAfterRefusal, .promptOpen: 5
        case .rejectedPassword, .rejectedCode: 6
        case .tooManyFailures: 7
        case .wrongSite, .noForm, .ambiguousForm, .pageNotReady, .pageRefusedInput, .pageChanged, .unsafeForm, .noCodeStep,
            .codeNeeded, .unclear, .clockMovedBack:
            8
        case .browserUnreachable: 9
        case .unknownLabel, .noAccounts: 10
        case .approvalUnavailable, .keyRefused, .unprotectedKey, .damagedAccount, .unsafeFolder: 11
        case .storage, .sessionUnavailable, .internalError: 1
        }
    }
}
