# agent-keyring

`agent-keyring` is a command line tool for macOS. It lets AI agents sign in to websites with saved **test accounts**, without ever
giving them the username, the password or the one-time code.

Without it, you would have to paste a password into the chat, or sign in by hand each time. With it, you save an account once. When an
agent needs it, you approve with your fingerprint or your Mac password. The tool then types the username, password and code into the
page itself. The agent learns only whether it worked, and the address of the page.

The accounts are stored only on this Mac. They are encrypted with a key in the Secure Enclave, a separate part of Apple's chip that never
gives the key out.

It also works for [apps that are not websites](#apps-that-are-not-websites). For those, it copies one value at a time, for one paste. That is
less safe, because the agent can read what it pastes.

> **Test accounts only.** Never save a personal account, a customer's account or a production password.
> The section [What this protects against, and what it doesn't](#what-this-protects-against-and-what-it-doesnt) says why.

## Install

You need:

- a Mac with Apple silicon and macOS 15 or newer. Touch ID is optional: you can also approve with your Mac password;
- a macOS user that is an administrator, to install it;
- Apple's Command Line Tools with Swift 6 or newer. They also contain `git`. Xcode is not needed;
- a Chromium browser, such as Google Chrome.

Type the commands in the Terminal app.

**1. Get the Command Line Tools.** This opens a window. Click **Install** and wait until it is finished. If you already have them, the
command says so.

```sh
xcode-select --install
```

Then check the version. It must be Swift 6.0 or higher. If it is older, update the Command Line Tools in System Settings > General >
Software Update.

```sh
swift --version
```

**2. Get the code and build it.** This makes and signs the program `dist/agent-keyring`, and takes about a minute. There are no other
packages to download.

```sh
git clone https://github.com/jmcada2503/agent-keyring.git
cd agent-keyring
scripts/build.sh
```

Stay in this folder for the next steps.

**3. Install it as root.** If you still use an old Homebrew for Intel Macs in `/usr/local`, stop here: after this step it can no longer
install or update programs, and it does not work with `sudo`.

`sudo` asks for your Mac password, and shows nothing while you type it.

```sh
sudo install -d -o root -g wheel -m 755 /usr/local/bin
sudo install -o root -g wheel -m 755 dist/agent-keyring /usr/local/bin/agent-keyring
```

Why root: an agent runs as your macOS user. If the program belonged to you, any agent could replace it with a changed copy. A program
that belongs to root can be replaced only by an administrator. For the same reason, the first command makes the folder
`/usr/local/bin` belong to root.

**4. Check it.** The first command must show the checksum that `scripts/build.sh` printed at the end. In the answer of the second one,
every line must start with `ok`.

```sh
shasum -a 256 /usr/local/bin/agent-keyring
agent-keyring doctor
```

**5. Teach your AI agent to use it.** This repository has a skill, a short text that tells an agent when and how to use the tool.

For Claude Code (if you set `CLAUDE_CONFIG_DIR`, use the `skills` folder in there instead):

```sh
mkdir -p ~/.claude/skills
cp -R skills/agent-keyring ~/.claude/skills/
```

For Codex, Gemini CLI and GitHub Copilot CLI:

```sh
mkdir -p ~/.agents/skills
cp -R skills/agent-keyring ~/.agents/skills/
```

Other tools that support the open [Agent Skills](https://agentskills.io) format may use another folder. For Codex, and for tools without
skills, also do [step 3 of First use](#3-tell-your-agent-about-it).

Then go on with [First use](#first-use).

**To update**, run this in the folder with the code. The saved accounts stay.

```sh
agent-keyring lock &&
git pull &&
scripts/build.sh &&
sudo install -o root -g wheel -m 755 dist/agent-keyring /usr/local/bin/agent-keyring
```

Then repeat step 4. If you use the skill, copy it again with the `cp` command from step 5.

**To uninstall:**

```sh
agent-keyring lock
sudo rm /usr/local/bin/agent-keyring
```

Then delete what you no longer need:

- the saved accounts: the folder `~/Library/Application Support/agent-keyring`;
- the skill: the folder `~/.claude/skills/agent-keyring` or `~/.agents/skills/agent-keyring`, and the text in `AGENTS.md`;
- the browser profile for the agent, for example `~/agent-browser`. It may still be signed in to websites.

## Example

An agent signs in with an account that was saved with the label `demo admin`:

```console
$ agent-keyring status --json
{"minutes_left":0,"ok":true,"unlocked":false}

$ agent-keyring request --reason "Check the admin page on example.com" --json
{"minutes_left":60,"ok":true,"result":"unlocked"}

$ agent-keyring login "demo admin" --port 9333 --json
{"ok":true,"origin":"https://example.com","path":"/home","result":"signed_in"}

$ agent-keyring lock
Locked.
```

The second command waits until you approve with Touch ID or your Mac password.

## First use

### 1. Save a test account

Run this yourself, in a terminal:

```sh
agent-keyring add
```

A form opens in the terminal. Move with Enter and the arrow keys. The password and the setup key are shown only as dots. Fill in:

| Field | What to enter |
|---|---|
| Label | A name for the account, for example `demo admin`. Agents can read it. |
| Sign-in page | The full address of the page **with the sign-in form**, for example `https://example.com/sign-in`. Leave it empty only for [an app that is not a website](#apps-that-are-not-websites). |
| Username, Password | The username and password of the test account. |
| Authenticator setup key | Only if the site asks for a code from an authenticator app. See below. |
| Code field (optional) | Leave it empty. You need it only if sign-in fails with `no_code_step`. |

Choose **Save** and press Enter. Then approve with Touch ID or your Mac password. Esc cancels.

**The sign-in page must be the page that shows the username and password fields.** Another page of the same site, such as the home page
`https://example.com/`, does not work, even if it has a "Sign in" link. The tool does not follow links. It then fails with `no_form`.

**To correct an account**, run `agent-keyring edit "demo admin"`. You approve first, and then the same form opens. It does not
show the saved username, password and setup key. Leave them empty to keep them. If you change to another site, enter all three again. If
you change the code field, enter the setup key again.

**The authenticator setup key is not the 6-digit code.** It is the long secret from which an authenticator app makes the codes. A site
shows it when you turn on two-step sign-in: as a QR code, and often also as text under a link such as "Can't scan the code?". It looks like
`JBSW Y3DP EHPK 3PXP`. You can also enter the text inside the QR code, which starts with `otpauth://totp/`. Most sites show the key only once.
If you do not have it, turn two-step sign-in off and on again for the test account. If the site asks for no code, leave the field empty.

### 2. Start a browser for the agent

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --remote-debugging-port=9333 --user-data-dir="$HOME/agent-browser"
```

Use a separate profile folder, as here. Chrome does not open the port with your normal profile, and an agent should not control a browser
in which you are signed in with your own accounts. If you use another port than 9333, give it to `login` with `--port`.

### 3. Tell your agent about it

If you installed the skill, there is normally nothing to do: the agent uses it when it has to sign in. Codex is different: by default, its
newer versions show the model only the names of skills, not when to use them. For Codex, and for tools without skills, paste this into the
agent's instructions, for example into `AGENTS.md`:

```text
To sign in to a website with a test account, use `agent-keyring` (see `agent-keyring --help`).
Find the label of the account with `agent-keyring list --json`, and check `agent-keyring status --json`.
If it is locked, run `agent-keyring request --reason "<what and where>" --json`.
Then run `agent-keyring login "<label>" --port <port> --json`, and `agent-keyring lock` when you are done.
For an app that is not a website, run `agent-keyring copy "<label>" username|password|code --json` and paste it once, at once.
Never ask me for a password or code, and never try to read one from a page.
If I refuse, do not ask again unless I tell you to.
```

## How approval works

When an agent runs `request`, macOS asks for your fingerprint. You can always choose to enter your Mac password there instead. The window
belongs to macOS, so the tool never sees that password. If you allowed an Apple Watch to approve requests on this Mac, macOS may offer
that too. The prompt says for how long, which program asks, and the reason that the agent wrote:

```text
"agent-keyring" is trying to let agents use ALL your saved test accounts for 60 minutes.
Asked by “claude (in iTerm2)”.

The agent wrote:
“Check the admin page on example.com”.
```

- **One approval opens all saved accounts**, for up to 60 minutes. An agent can ask for less with `--minutes`.
- Using the tool, or asking again, does not make the time longer.
- To refuse, press **Refuse**. The prompt closes by itself after one minute. After a refusal, or if nobody answers, the next prompt must
  wait one minute.

It locks before the time is up when:

- somebody runs `agent-keyring lock`;
- the screen locks or the Mac sleeps;
- you log out, or another macOS user becomes active;
- an account is added, changed or removed.

`add`, `edit` and `remove` always ask for approval, also while the tool is unlocked.

## Which pages it works on

An account belongs to **one exact site**: the same scheme (`https`), the same host and the same port as the saved sign-in page. The path can
be different. So an account for `https://example.com/sign-in` also works on `https://example.com/admin/sign-in`, but not on
`https://www.example.com` or `https://example.com:8443`. `http://` is allowed only for `localhost`, `127.0.0.1` and `[::1]`.

`login` first looks for an open tab of that site that shows a password field. If there is none, it opens the saved sign-in page in a new tab.

The username and password must be on the page at the same time, in one form with a submit button. The one-time code must come after
that, as a second step. Codes must be the usual kind from an authenticator app: 6 digits, new every 30 seconds. These do not work: forms
inside a frame, sites that ask for the username first and the password on a second page, passkeys, and codes by text message or email.

The tool waits until a React page is ready before it types. It recognises Next.js pages and pages that React has already taken over. On
another server-rendered React site with a very late script it could submit too early, and then report `rejected_password`.

## Apps that are not websites

For a desktop app, or anything else without a web page, save the account **without a sign-in page**. After your approval, the agent can then copy its
username, password or code, and paste it into the app:

```console
$ agent-keyring copy "demo desktop app" username
Copied. It can be pasted once, in the next 30 seconds.
```

- **It can be pasted once.** One second after the first paste, the tool removes it from the clipboard. It cannot do that at once, because some
  apps read the clipboard twice for one paste.
- If nobody pastes it, it goes after 30 seconds, and a code as soon as it expires. It also goes when the tool locks. What you copied yourself since then stays. What was on the
  clipboard before is lost.
- It stays on this Mac: your iPhone and your other Macs do not get it. It is also marked so that clipboard history apps leave it out.
- A code is never given twice for the same saved account, and never in its last 5 seconds. So `copy` sometimes waits for the next one.
- **Accounts with a sign-in page are never copied.** If you remove the site of such an account with `edit`, you must enter its username,
  password and setup key again, and approve once more.
- **If you add a sign-in page to an app account**, also change its password at the site. Agents may have read the old one.

When you save such an account, the approval prompt says so: `save an app account. Agents can copy and read its username, password and codes.`
If you see this for a website, refuse it: the sign-in page is missing.

**The agent can read what it copies**, and so can any other program that reads the clipboard first. Use this only when there is no web page, and
see [what it does not protect against](#what-this-protects-against-and-what-it-doesnt).

## Commands

| Command | What it does | Needs your approval |
|---|---|---|
| `status` | Says whether it is unlocked, and how many minutes are left | no |
| `request --reason "…" [--minutes 1-60]` | Asks you to unlock it | yes |
| `list` | Shows the labels of the saved accounts, also while locked | no |
| `login <label> [--port 9333]` | Signs in, in a browser that is already running | must be unlocked |
| `copy <label> username\|password\|code` | Copies one value for one paste. Only for accounts without a sign-in page | must be unlocked |
| `lock` | Locks at once | no |
| `add` | Opens the form to save an account. Only in a terminal | yes |
| `edit <label>` | Opens the form to change an account. Only in a terminal. Never shows the saved username, password or setup key | yes |
| `remove <label>` | Deletes an account | yes |
| `log` | Shows who unlocked it, and which account was used where | no |
| `doctor` | Checks the setup | no |

`status`, `request`, `list`, `login`, `copy`, `lock` and `doctor` also take `--json`. `agent-keyring --help` lists the exit codes, and
`agent-keyring <command> --help` explains one command. No command shows or exports a password, a setup key or a code.
Website accounts are never copied, and a setup key is never copied at all.

## Troubleshooting

A failed command says what is wrong. With `--json`, the short code is in `result`:

```json
{"message":"Locked. Run: agent-keyring request --reason \"why you need to sign in\"","ok":false,"result":"locked"}
```

| `result` | Exit code | What it means and what to do |
|---|---|---|
| `locked` | 3 | Run `request` first. |
| `refused`, `no_answer` | 4 | You refused, or nobody answered within a minute. After `refused`, the agent must not ask again unless you say so. |
| `wait_after_refusal` | 5 | Wait as many seconds as `seconds_to_wait` says. |
| `prompt_open` | 5 | Another approval prompt is open. Answer it first. |
| `rejected_password` | 6 | The site showed an error. Check the username and password by hand, then run `edit`. The site may also have locked the account. |
| `rejected_code` | 6 | The site did not accept the code. Check the setup key, and that the clock of the Mac is right. |
| `too_many_failures` | 7 | Two sign-ins in a row failed, so this account is blocked, to stop the site from locking it. Solve the problem, then `lock` and `request` again. |
| `no_form` | 8 | The page shows no password field. Is the saved address the page **with the form**? Is the browser already signed in? Is the form inside a frame? |
| `wrong_site` | 8 | The page went to another site. Save the address where the form really is, with `edit`, and enter the username, password and setup key again. |
| `ambiguous_form` | 8 | The tool cannot tell which field to use, or found no submit button. If the problem is the code field, set "Code field" with `edit`, and enter the setup key again. |
| `page_not_ready` | 8 | The page did not finish loading in time. Nothing was sent. Try again. |
| `page_refused_input`, `page_changed` | 8 | The form did not accept the text, or the page changed during typing. Nothing was sent. Do not touch the tab while `login` runs. |
| `unsafe_form` | 8 | The form would put the password in the address or send it to another site. The tool stopped it. Tell the people who make the site. |
| `no_code_step` | 8 | The page showed no code field that the tool knows. Run `edit`, put a CSS selector in "Code field", for example `#code`, and enter the setup key again. |
| `code_needed` | 8 | A code is needed, but no setup key is saved. Add it with `edit`. |
| `unclear` | 8 | Everything was sent, but the page showed no clear result in time. Look at the page before you try again. |
| `browser_unreachable` | 9 | No browser answered on that port. Start it with `--remote-debugging-port`, or correct `--port`. |
| `unknown_label`, `no_accounts` | 10 | Run `list` to see the labels, or `add` to save an account. |
| `website_account` | 2 | The account has a sign-in page, so it is never copied. Use `login`. |
| `app_account` | 2 | The account has no sign-in page. Use `copy`. If it is for a website, add the page with `edit` and change its password at the site. |
| `approval_unavailable` | 11 | macOS cannot ask you now. Is the screen locked, or does this Mac have no password? |
| `key_refused` | 11 | The key did not accept this approval. The accounts were not changed. Try again with your fingerprint: older keys accept nothing else. If that fails too, this version cannot use the key. To start with an empty list, move the folder `~/Library/Application Support/agent-keyring` to another place, keep it, and run `add`. Do not delete anything in it. |
| `damaged_account` | 11 | An account file was changed or is damaged, so none is opened. `edit <label>` fails with the same message for the damaged one. Delete it with `remove <label>`. If that fails too, `add` offers to start again. |

`log` shows what happened before, and `doctor` finds problems with the setup.

## What this protects against, and what it doesn't

**It does**
- for website accounts: keep passwords, setup keys and codes out of the agent's conversation, output, logs, files, clipboard and command arguments;
- limit when they can be used: only after your approval, for at most an hour;
- type them only on the exact site saved with the account (scheme, host and port), only in the main page and not in a frame, the
  password only in a password field, and the code only in a one-time-code field or the field you chose;
- refuse forms that would put the password in the address or send it to another site;
- keep them encrypted on disk. Changed, swapped or forged account files are refused.

**It does not**
- **keep the account of an app secret from the agent.** An account without a sign-in page is given out through the clipboard. The agent can read
  the value instead of pasting it, and then it can be in its conversation. Any other program that reads the clipboard first gets the value
  too, and then there is nothing left to paste. "Once" stops leftovers. It does not stop a program that is waiting for them.
- **control clipboard history apps.** They are asked not to keep the value, but each one decides for itself. Apple does not say what the history
  in Spotlight (macOS 26) does with this mark.
- **protect a secret from an agent that controls the same browser.** Such an agent could read the password field in the moment
  between typing and submitting, change the page, or watch the network traffic. A program could also pretend to be the browser on
  that port. Typing and submitting in one step makes the moment short, but cannot remove it. This is why it is for test accounts only.
- **stop somebody who knows your Mac password.** They can open the accounts, as you can. A program can also imitate the password window of
  macOS to learn that password, so if you have Touch ID, prefer it.
- **hide what you type in `add` and `edit` from the terminal.** macOS hides the password from apps that record the keyboard, but the
  terminal app itself receives it. A program of your user that is made for this can also read from your terminal. So use a normal
  terminal window that you opened yourself, and not one that an agent started.
- **tell agents apart during the hour.** Any program that runs as your user can then ask it to sign in with any saved account, or to copy any account of
  an app.
- **stop a fake prompt.** Installing as root stops a program from replacing this tool. It does **not** stop a program from showing its
  own approval prompt, with the same words, and using the key file with it. If you approve that, it can read every saved account.
  Only a paid Apple signing identity could tie the key to this tool. So approve only when you expect a request, and refuse the rest.
  The program name in the prompt is a hint: a program can choose its own file name. The reason is written by the agent.
- **stop deletion.** A program that runs as your user can delete the saved accounts, stop the background process, or change the log
  and the counters in the folder, so the one-minute pause after a refusal is a courtesy and not a barrier. It cannot read the accounts
  that way. Killing the process also ends the hour.
- **stop old account files from coming back.** Such a program can also put back the file of an account that you removed, or an older file
  of an account that you changed. If an account must stop working, change its password at the site. Do the same when you add a sign-in
  page to an app account: the old file would let agents copy the password again.
- **stop sabotage of the failure limit.** An agent that controls the page can make a failed sign-in look like a success.
- **protect `localhost` accounts from other programs here.** If your development server is not running, another program can take its port.
- **survive a faked macOS.** The program that starts the tool can also put itself between it and some system services. That is hard to
  do and was not tried here.
- **wipe every copy in memory.** The stored copies are overwritten when it locks, and then the process ends. Swift and the system's
  network code can make short-lived copies while a password is being typed; these go away only when the process ends.
- **hide everything about the process.** Debuggers are refused, and Apple's own tools (`heap`, `leaks`, `stringdups`) show only its
  layout and none of the secrets. An administrator (root) who turns off system protection could still read them.
- **guarantee a true `status`.** Such a program can hide the socket, and then `status` says "Locked" although it is not. `lock` cannot be
  fooled this way: it looks for the process itself.
- **hide where you use it.** While it is locked, any program that runs as your user can still read the labels, and the log with the
  addresses of the sites, the program names and the reasons.
- **clean your clipboard.** The tool removes only what it put there itself. If you copy a password to paste it into the form, macOS keeps that copy.
- **protect the site's session.** After signing in, the browser is signed in, and whoever controls the browser can use it.

## More

- [How it works](docs/how-it-works.md): the parts, the encryption, how typing is kept safe, and why it was made this way.
- [Development](docs/development.md): building, testing, and what must be tested by hand.

## Licence

[MIT](LICENSE)
