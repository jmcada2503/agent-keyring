---
name: agent-keyring
description: Sign in to a website with a saved test account on this Mac, without seeing the username, password or one-time code. It can also paste a saved test account into a desktop app. Use when a browser task needs a signed-in page, when a page or app shows a sign-in form or asks for an authenticator code, or when the user mentions agent-keyring or a test account. Do not use for personal or production accounts, or to sign in to command line tools and APIs.
---

# Sign in with agent-keyring

`agent-keyring` types the credentials of saved test accounts into a web page. You never see them. The person approves with a
fingerprint or their Mac password.

## Steps

1. Use a Chromium browser that runs with a remote debugging port. Know its port. If you start one, give it its own profile folder:
   `--remote-debugging-port=9333 --user-data-dir=<folder>`.
2. Check the state: `agent-keyring status --json`.
3. If `unlocked` is false, ask once:
   `agent-keyring request --reason "<what you will do, and on which site>" --json`.
   The person reads the reason in the prompt, so write one short, clear sentence. The command waits for up to one minute.
4. Find the account: `agent-keyring list --json`. If no label clearly fits, ask the person which one to use.
5. Sign in: `agent-keyring login "<label>" --port <port> --json`. It uses an open tab of that site with a sign-in form, or opens the saved
   sign-in page in a new tab. Do not touch the tab while it runs.
6. `"result":"signed_in"` means it worked. Go on in that tab.
7. Run `agent-keyring lock` when you no longer need to sign in.

## Rules

- Never ask the person for a password, a setup key or a code. Never try to read one from a page, a file, the network or memory.
- If the result is `refused`, stop. Do not ask again unless the person tells you to.
- After any other failure, read `message` and fix the cause before you try again. Two failures in a row block the account.
- Do not run `add`, `edit` or `remove`. If an account is missing or wrong, tell the person which command to run.
- Use it for test accounts only.

## Apps that are not websites

Some accounts are saved for a desktop app. `login` then answers `app_account`. Use `copy` after the same approval:

1. Click into the username field of the app.
2. Run `agent-keyring copy "<label>" username --json`, and paste right away with Cmd-V. It can be pasted once, within 30 seconds.
3. Check that the field is filled. Then do the same with `password`, and with `code` if the app asks for one. Copy one value at a time. `code` can
   take up to 35 seconds.

Never read the clipboard, for example with `pbpaste`: that uses up the one paste, and shows you a secret. Paste only into the sign-in form of
the app that the account is for. `website_account` means that the account is for a website: use `login`.

## Common results

| `result` | What to do |
|---|---|
| `locked` | Run `request`. |
| `no_answer`, `wait_after_refusal` | Tell the person that you are waiting for their approval. Wait for their answer before you ask again. |
| `no_form` | The browser may already be signed in. Look at the page. |
| `rejected_password`, `rejected_code` | Tell the person. They can correct the account with `agent-keyring edit "<label>"`. |
| `browser_unreachable` | Start the browser with a debugging port, or correct `--port`. |
| `no_accounts`, `unknown_label` | Ask the person to run `agent-keyring add` in their own terminal. |

If the command is not found, tell the person that agent-keyring is not installed. `agent-keyring --help` explains every command.
