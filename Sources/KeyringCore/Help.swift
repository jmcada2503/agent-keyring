enum Help {
    static let main = """
        agent-keyring: sign in to websites with saved test accounts, without ever seeing a password.

        For agents, in this order:
          agent-keyring status --json                      Is it unlocked?
          agent-keyring request --reason "…" --json        If locked: asks the person to approve. Waits up to a minute.
          agent-keyring list --json                        Which accounts are there?
          agent-keyring login "<label>" --port 9333 --json Signs in, in a browser that is already running
          agent-keyring lock                               Locks again. Do this when you no longer need it.

        For the person:
          add, edit <label>, remove <label>                Manage the test accounts (needs approval)
          log                                              Who unlocked it, and what was used where
          doctor                                           Checks the setup

        Run agent-keyring <command> --help for details.

        What agents should know
          - An approval lasts at most 60 minutes and covers all accounts. Using the tool does not extend it.
          - It also locks when the screen locks, the Mac sleeps, the user changes or logs out, or an account is changed.
          - No command can show, copy or export a password or code. Do not look for one, and do not ask the person for it.
          - login types only on the site saved with the account. It makes one attempt. After two failures in a row the account
            stays blocked until the tool is locked and unlocked again.
          - If the person refuses, do not ask again unless they tell you to.
          - Use it with test accounts only.

        Exit codes
          0  done                                    7  blocked after two failed sign-ins
          1  problem inside the tool                 8  the page did not allow a safe or clear sign-in
          2  wrong arguments                         9  no browser on that port
          3  locked: use request                    10  unknown label, or no accounts saved
          4  refused, cancelled or not answered     11  setup problem: run doctor, or tell the person
          5  wait, then try again
          6  the site rejected the password or code

        With --json, the answer is one line: {"ok": true or false, "result": "<short code>", "message": "<on failure>", …}
        """

    static let commands: [String: String] = [
        "add": """
        agent-keyring add
        Opens a form in the terminal where the person saves a test account: a label, the sign-in page, the username, the
        password and the authenticator setup key. Needs approval. Test accounts only. Agents must not run this.
        """,
        "edit": """
        agent-keyring edit <label>
        Opens a form in the terminal to change a saved account. Needs approval. It never shows the saved username, password
        or setup key; leave them empty to keep them. A new site needs the password and the setup key again, and a new code
        field needs the setup key again.
        Agents must not run this.
        """,
        "remove": "agent-keyring remove <label>\nDeletes a saved account. Needs approval.",
        "list":
            "agent-keyring list [--json]\nShows the labels of the saved accounts, and nothing else. Works while locked.\nJSON: {\"ok\":true,\"labels\":[\"…\"]}",
        "status":
            "agent-keyring status [--json]\nSays whether the tool is unlocked and how many minutes are left.\nJSON: {\"ok\":true,\"unlocked\":true,\"minutes_left\":42}",
        "request": """
        agent-keyring request --reason "why you need to sign in" [--minutes 1-60] [--json]
        Asks the person to approve with a fingerprint or the Mac password, and waits up to a minute. Then all accounts can be
        used for 60 minutes, or for fewer if you ask for fewer. The person sees your reason, so say in one short sentence what
        you will do and where.
        If it is already unlocked, nothing changes and the time is not extended.
        After a refusal, or if nobody answers, the next request must wait ("seconds_to_wait").
        JSON: {"ok":true,"result":"unlocked","minutes_left":60}
        Results: unlocked, already_unlocked, refused, no_answer, wait_after_refusal, prompt_open, no_accounts, approval_unavailable, …
        """,
        "login": """
        agent-keyring login <label> [--port 9333] [--json]
        Signs in with a saved account, in a Chromium browser that already runs with --remote-debugging-port on this Mac.
        It uses an open tab with the sign-in form, or opens the saved sign-in page in a new tab. It types the username, the
        password and the one-time code itself, and waits for the result. This can take up to two minutes, because a code is
        never used twice. Do not touch the tab while it runs.
        JSON: {"ok":true,"result":"signed_in","origin":"https://…","path":"/…"}
        On failure "result" says why, for example: rejected_password, rejected_code, no_form (often: already signed in),
        wrong_site, page_not_ready, unclear, too_many_failures, browser_unreachable.
        """,
        "lock": "agent-keyring lock [--json]\nWipes the accounts from memory and locks at once. Always allowed.",
        "log":
            "agent-keyring log\nShows when the tool was unlocked and by which program, and which account was used where, with the result. No secrets.",
        "doctor":
            "agent-keyring doctor [--json]\nChecks Touch ID or the Mac password, the key, the folder and how the program is installed, without unlocking.",
    ]
}
