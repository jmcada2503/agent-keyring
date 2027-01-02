# agent-keyring

`agent-keyring` lets AI agents on your Mac sign in to websites with saved **test accounts**, without seeing the username, the password or
the one-time code. You save an account once. When an agent needs it, you approve with your fingerprint or your Mac password, and the tool
types everything into the page itself. The accounts are stored encrypted, only on this Mac.

> **Test accounts only.** Never save a personal account, a customer's account or a production password. See [Security](#security).

## Install

You need a Mac with Apple silicon, macOS 15 or newer, and a Chromium browser such as Google Chrome.

**1. Download and install it.** It is installed as root, so that no agent can replace it. Stop here if you use an old Intel Homebrew in
`/usr/local`: it could no longer install or update programs.

```sh
curl -fLO https://github.com/jmcada2503/agent-keyring/releases/latest/download/agent-keyring.tar.gz &&
tar -xzf agent-keyring.tar.gz &&
cd agent-keyring &&
sudo install -d -o root -g wheel -m 755 /usr/local/bin &&
sudo install -o root -g wheel -m 755 agent-keyring /usr/local/bin/agent-keyring
```

Do not download it with a browser: macOS would block it, because it is not notarized by Apple.

**2. Check it.** The checksum must be the one on the [release page](https://github.com/jmcada2503/agent-keyring/releases/latest), and every
line of `doctor` must start with `ok`:

```sh
shasum -a 256 /usr/local/bin/agent-keyring
agent-keyring doctor
```

**3. Add the skill**, so that your AI agent knows how to use it. It works from any folder. This is for Claude Code. For Codex, Gemini CLI and GitHub Copilot CLI, use
`~/.agents/skills` instead.

```sh
mkdir -p ~/.claude/skills &&
curl -fsSL https://github.com/jmcada2503/agent-keyring/releases/latest/download/agent-keyring.tar.gz |
tar -xz -C ~/.claude/skills --strip-components 2 agent-keyring/skills
```

GitHub builds this package from the code here, so you trust GitHub and this repository. You can also
[build it yourself](docs/development.md#building).

Next: [save your first account](#first-use).

## First use

**1. Save a test account.** Run this yourself, in a terminal, and fill in the form:

```sh
agent-keyring add
```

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

The prompt shows the name of the program and the reason that the agent wrote. One approval opens **all** saved accounts for up to 60 minutes. It locks earlier if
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

| `result` | What to do |
|---|---|
| `website_account` | The account is for a website. Use `login`, not `copy`. |
| `app_account` | The account has no sign-in page. Use `copy`. If it is for a website, add the page with `edit`, and change its password at the site. |
| `locked` | Run `request` first. |
| `refused`, `no_answer` | You refused, or did not answer within a minute. After `refused`, the agent must not ask again unless you say so. |
| `wait_after_refusal` | Wait `seconds_to_wait` seconds. |
| `prompt_open` | Answer the approval prompt that is already open. |
| `rejected_password` | Try the username and password by hand, then correct them with `edit`. The site may also have locked the account. |
| `rejected_code` | Check the setup key, and the clock of the Mac. |
| `too_many_failures` | Two sign-ins in a row failed. Solve the problem, then `lock` and `request` again. |
| `no_form` | No password field. Is the saved page the one with the form? Is the browser already signed in? Is the form inside a frame? |
| `wrong_site` | The page went to another site. Save that address with `edit`, and enter the username, password and setup key again. |
| `ambiguous_form` | The tool cannot tell which field or button to use. If it is the code field, do the same as for `no_code_step`. |
| `no_code_step` | No code field was found. With `edit`, put its CSS selector in "Code field", for example `#code`, and enter the setup key again. |
| `code_needed` | Add the setup key with `edit`. |
| `page_not_ready` | The page loaded too slowly. Nothing was sent. Try again. |
| `page_refused_input`, `page_changed` | Nothing was sent. Do not touch the tab while `login` runs. |
| `unsafe_form` | The form would put the password in the address or send it to another site. Tell the people who make the site. |
| `unclear` | Everything was sent, but the result is not clear. Look at the page before you try again. |
| `browser_unreachable` | Start the browser with `--remote-debugging-port`, or correct `--port`. |
| `unknown_label`, `no_accounts` | Run `list` to see the labels, or `add` to save an account. |
| `approval_unavailable` | macOS cannot ask you now. Is the screen locked, or does this Mac have no password? |
| `key_refused` | Try again with your fingerprint: older keys accept nothing else. If that fails too, move the folder `~/Library/Application Support/agent-keyring` to another place, keep it, and run `add`. Do not delete anything in it. |
| `damaged_account` | An account file was changed or is damaged. Delete the account with `remove`. If that fails, `add` offers to start again. |

Some sites do not work at all: see [Which pages it works on](docs/how-it-works.md#which-pages-it-works-on).

</details>

## Security

- The tool never gives an agent the username, password or code of a website account, and opens nothing without your approval.
- An agent that controls the browser could still read a password while it is typed, and one approval opens all accounts. So save test
  accounts only.
- Read the [full list of limits](docs/security.md) before you trust it.

## Update or uninstall

To update, run `agent-keyring lock` and do the [Install](#install) steps again. Your saved accounts stay.

To uninstall, run `agent-keyring lock` and `sudo rm /usr/local/bin/agent-keyring`. Then delete the saved accounts in
`~/Library/Application Support/agent-keyring`, the copied skill, and the browser profile of the agent (for example `~/agent-browser`).

## More

[How it works](docs/how-it-works.md) · [Development](docs/development.md) · [MIT licence](LICENSE)
