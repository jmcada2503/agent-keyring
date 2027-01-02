# agent-keyring

`agent-keyring` lets AI agents on your Mac sign in to websites with saved **test accounts**, without seeing the username, the password or
the one-time code. You save an account once. When an agent needs it, you approve with your fingerprint or your Mac password, and the tool
types everything into the page itself. The accounts are stored encrypted, only on this Mac.

> **Test accounts only.** Never save a personal account, a customer's account or a production password. See [Security](#security).

## Install

You need a Mac with Apple silicon, macOS 15 or newer, a Chromium browser such as Google Chrome, and Apple's Command Line Tools with
Swift 6 or newer (`xcode-select --install`).

**1. Build and install the tool.** It is installed as root, so that no agent can replace it. Stop here if you use an old Intel Homebrew in
`/usr/local`: it could no longer install or update programs.

```sh
git clone https://github.com/jmcada2503/agent-keyring.git
cd agent-keyring
scripts/build.sh
sudo install -d -o root -g wheel -m 755 /usr/local/bin
sudo install -o root -g wheel -m 755 dist/agent-keyring /usr/local/bin/agent-keyring
```

**2. Check it.** The checksum must be the one that `build.sh` printed, and every line of `doctor` must start with `ok`:

```sh
shasum -a 256 /usr/local/bin/agent-keyring
agent-keyring doctor
```

**3. Add the skill**, so that your AI agent knows when and how to use the tool. For Claude Code:

```sh
mkdir -p ~/.claude/skills
cp -R skills/agent-keyring ~/.claude/skills/
```

For Codex, Gemini CLI and GitHub Copilot CLI, use `~/.agents/skills` instead.

Next: [save your first account](#first-use). See also [Update or uninstall](#update-or-uninstall).

## First use

**1. Save a test account.** Run this yourself, in a terminal, and fill in the form:

```sh
agent-keyring add
```

- **Label:** a name for the account. Agents can read it.
- **Sign-in page:** the page that shows the username and password fields, not the home page.
- **Authenticator setup key:** only if the site asks for a code. The `otpauth://` address works too.
- **Code field:** leave it empty. It is only for sites where the tool does not find the field for the code.

To correct an account later, run `agent-keyring edit "<label>"`.

**2. Start a browser for the agent**, with its own profile, so that it cannot use your own accounts:

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --remote-debugging-port=9333 --user-data-dir="$HOME/agent-browser"
```

**3. Ask your agent to sign in.** With the skill, it knows what to do. For Codex, and for tools without skills, also add this to `AGENTS.md`:

```text
To sign in with a test account, use `agent-keyring`. Run `agent-keyring --help` first and follow it.
Never ask me for a password or code. If I refuse a request, do not ask again unless I tell you to.
```

## Approval

The prompt of macOS shows which program asks, and why. One approval opens **all** saved accounts for up to 60 minutes. It locks earlier if
the screen locks, the Mac sleeps, or somebody runs `agent-keyring lock`. Refuse every request that you do not expect.

## Apps that are not websites

For a desktop app, leave the sign-in page empty. The agent can then copy the username, password or code with `agent-keyring copy`, and paste
it once within 30 seconds. **The agent can read what it copies**, so use this only when there is no web page.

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

Most commands also take `--json`. `agent-keyring <command> --help` explains one command. No command shows a password, a setup key or a code.

## Troubleshooting

`agent-keyring doctor` finds problems with the setup, and `agent-keyring log` shows what happened before.

<details>
<summary>What each error means, and what to do</summary>

With `--json`, a failed command gives a short code in `result`:

| `result` | Exit code | What to do |
|---|---|---|
| `website_account` | 2 | The account is for a website. Use `login`, not `copy`. |
| `app_account` | 2 | The account has no sign-in page. Use `copy`. If it is for a website, add the page with `edit`, and change its password at the site. |
| `locked` | 3 | Run `request` first. |
| `refused`, `no_answer` | 4 | You refused, or did not answer within a minute. After `refused`, the agent must not ask again unless you say so. |
| `wait_after_refusal` | 5 | Wait `seconds_to_wait` seconds. |
| `prompt_open` | 5 | Answer the approval prompt that is already open. |
| `rejected_password` | 6 | Try the username and password by hand, then correct them with `edit`. The site may also have locked the account. |
| `rejected_code` | 6 | Check the setup key, and the clock of the Mac. |
| `too_many_failures` | 7 | Two sign-ins in a row failed. Solve the problem, then `lock` and `request` again. |
| `no_form` | 8 | No password field. Is the saved page the one with the form? Is the browser already signed in? Is the form inside a frame? |
| `wrong_site` | 8 | The page went to another site. Save that address with `edit`, and enter the username, password and setup key again. |
| `ambiguous_form` | 8 | The tool cannot tell which field or button to use. If it is the code field, do the same as for `no_code_step`. |
| `no_code_step` | 8 | No code field was found. With `edit`, put its CSS selector in "Code field", for example `#code`, and enter the setup key again. |
| `code_needed` | 8 | Add the setup key with `edit`. |
| `page_not_ready` | 8 | The page loaded too slowly. Nothing was sent. Try again. |
| `page_refused_input`, `page_changed` | 8 | Nothing was sent. Do not touch the tab while `login` runs. |
| `unsafe_form` | 8 | The form would put the password in the address or send it to another site. Tell the people who make the site. |
| `unclear` | 8 | Everything was sent, but the result is not clear. Look at the page before you try again. |
| `browser_unreachable` | 9 | Start the browser with `--remote-debugging-port`, or correct `--port`. |
| `unknown_label`, `no_accounts` | 10 | Run `list` to see the labels, or `add` to save an account. |
| `approval_unavailable` | 11 | macOS cannot ask you now. Is the screen locked, or does this Mac have no password? |
| `key_refused` | 11 | Try again with your fingerprint: older keys accept nothing else. If that fails too, move the folder `~/Library/Application Support/agent-keyring` to another place, keep it, and run `add`. Do not delete anything in it. |
| `damaged_account` | 11 | An account file was changed or is damaged. Delete the account with `remove`. If that fails, `add` offers to start again. |

Some sites do not work at all: see [Which pages it works on](docs/how-it-works.md#which-pages-it-works-on).

</details>

## Security

- The tool never gives an agent the username, password or code of a website account, and opens nothing without your approval.
- An agent that controls the browser could still read a password while it is typed, and one approval opens all accounts. So save test
  accounts only.
- Read the [full list of limits](docs/security.md) before you trust it.

## Update or uninstall

To update, run this in the folder with the code. Your saved accounts stay. Then copy the skill again, as in [Install](#install).

```sh
agent-keyring lock &&
git pull &&
scripts/build.sh &&
sudo install -o root -g wheel -m 755 dist/agent-keyring /usr/local/bin/agent-keyring
```

To uninstall, run `agent-keyring lock` and `sudo rm /usr/local/bin/agent-keyring`. Then delete the saved accounts in
`~/Library/Application Support/agent-keyring`, the copied skill, and the browser profile of the agent (for example `~/agent-browser`).

## More

[How it works](docs/how-it-works.md) · [Security](docs/security.md) · [Development](docs/development.md) · [MIT licence](LICENSE)
