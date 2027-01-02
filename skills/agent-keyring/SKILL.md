---
name: agent-keyring
description: Sign in to a website with a saved test account on this Mac, without seeing the username, password or one-time code. It can also paste a saved test account into a desktop app. Use when a browser task needs a signed-in page, when a page or app shows a sign-in form or asks for an authenticator code, or when the user mentions agent-keyring or a test account. Do not use for personal or production accounts, or to sign in to command line tools and APIs.
---

# Sign in with agent-keyring

`agent-keyring` types the credentials of saved test accounts into a web page. You never see them. The person approves with a
fingerprint or their Mac password.

## Steps

1. Use a Chromium browser that runs with a remote debugging port, and know its port. If you start one, give it its own profile folder:
   `--remote-debugging-port=9333 --user-data-dir=<folder>`.
2. Find the account: `agent-keyring list --json`. This also works while locked. If the list is empty, ask the person to
   run `agent-keyring add`. If no label clearly fits, ask the person which one to use.
3. Check the state: `agent-keyring status --json`.
4. If `unlocked` is false, ask once:
   `agent-keyring request --reason "<what you will do, and on which site>" --json`.
   The person reads the reason in the prompt, so write one short, clear sentence. The command waits for up to one minute.
5. Sign in: `agent-keyring login "<label>" --port <port> --json`. Write the label exactly as `list` shows it. The command uses an open tab
   of that site with a sign-in form, or opens the saved sign-in page in a new tab. Do not touch the tab while it runs.
6. `"result":"signed_in"` means it worked. Go on in that tab.
7. When you are finished, run `agent-keyring lock`, also if you gave up.

`login` can take up to two minutes. Give `request` and `login` enough time, and do not stop them early.

## Rules

- Never ask the person for a password, a setup key or a code. Never try to read one from a page, a file, the network or memory.
- If the person refuses, stop. Do not ask again unless they tell you to.
- After any other failure, read `message` and fix the cause before you try again. Two failed sign-ins in a row block the account.
- Do not run `add`, `edit` or `remove`. If an account is missing or wrong, tell the person which command to run in their own terminal.

## Apps that are not websites

Some accounts are saved for a desktop app. `login` then answers `app_account`. Use `copy` after the same approval:

1. Click into the username field of the app.
2. Run `agent-keyring copy "<label>" username --json`, and paste right away with Cmd-V. It can be pasted once, within `seconds_to_paste` seconds.
3. Check that the field is filled. Then do the same with `password`, and with `code` if the app asks for one. Copy one value at a time. `code` can
   take up to 35 seconds, and may have only a few seconds left. If you were too late, copy it again.

Never read the clipboard, for example with `pbpaste`: that uses up the one paste, and shows you a secret. Paste only into the sign-in form of
the app that the account is for. `website_account` means that the account is for a website: use `login`.

## Common results

| `result` | What to do |
|---|---|
| `locked` | Run `request`. |
| `refused` | Stop, and tell the person what you could not do. |
| `no_answer` | Tell the person that you need their approval. Wait for their answer before you ask again. |
| `wait_after_refusal` | Wait `seconds_to_wait` seconds. Then ask again only if the person agreed. |
| `no_form` | The browser may already be signed in. Look at the page. If it is not, the saved address may be wrong: tell the person. |
| `rejected_password`, `rejected_code` | Do not try again. Tell the person. They can correct the account with `agent-keyring edit "<label>"`. |
| `unclear` | Look at the page before you try again. You may be signed in. |
| `too_many_failures` | Tell the person. Do not use `lock` and `request` to get more tries. |
| `browser_unreachable` | Start the browser with a debugging port, or correct `--port`. |
| `unknown_label` | Run `list` and use a label from there. |
| `no_accounts` | Ask the person to run `agent-keyring add`. |

If the command is not found, tell the person that agent-keyring is not installed. `agent-keyring --help` explains every command.
