# Development

## Building

You need an Apple silicon Mac with macOS 15 or newer, and Apple's Command Line Tools with Swift 6 or newer (`xcode-select --install`). Xcode is not needed. There are no other
packages to download.

```sh
git clone https://github.com/jmcada2503/agent-keyring.git &&
cd agent-keyring &&
scripts/build.sh
```

The script makes the release build, signs it with the hardened runtime, checks the signature, and puts the program in `dist/agent-keyring`. The
signature is "ad hoc": it needs no Apple account.

To install your own build, or to update to it, run this in the same folder. Nothing is installed if the build fails:

```sh
scripts/build.sh &&
sudo install -d -o root -g wheel -m 755 /usr/local/bin &&
sudo install -o root -g wheel -m 755 dist/agent-keyring /usr/local/bin/agent-keyring
```

Run `agent-keyring lock` before an update. Afterwards, `shasum -a 256 /usr/local/bin/agent-keyring` must show the checksum that the script
printed. It is not the one on the release page. Then [add the skill](../README.md#install).

Do not install the plain result of `swift build`. It has no hardened runtime, so other programs could read its memory. `agent-keyring doctor`
reports this.

Format the code with `swift format`. The settings are in `.swift-format`.

## Making a release

Push a tag that starts with `v`, for example `v1.0.0`. GitHub then builds the program and publishes it as a release, with its checksum. The
steps are in `.github/workflows/release.yml`. A pull request builds the same package, but does not publish it. No tests run there, so run
them first.

## Running the tests

The tests need the Chromium of [Playwright](https://playwright.dev/). They take the newest version in `~/Library/Caches/ms-playwright`. To
install it:

```sh
npx playwright install chromium
```

Without it, the test run crashes as soon as a test needs the browser.

All tests take about a minute after building. You can also run one group, or one test:

```sh
scripts/test.sh
scripts/test.sh --filter Locking
scripts/test.sh --filter wrongCode
```

Extra arguments go to `swift test`. Use the script and not `swift test` alone: it tells Swift where the test library is when Xcode is
not installed.

| File in `Tests/KeyringTests` | What it tests |
|---|---|
| `CoreTests` | One-time codes, comparing sites, encryption and files, the hour, the pause after a refusal, the text of the prompt |
| `CommandTests` | The commands, everything that locks, and odd messages on the socket |
| `SignInTests` | Signing in on good, slow, broken and hostile pages |
| `CopyTests` | `copy`: one paste, the time limit, locking, and that website accounts are refused |
| `AttackTests` | Attacks by a program of the same macOS user |
| `LeakTests` | That no secret is left anywhere |
| `LeakSearchFinds` | That the leak search itself works: it must find secrets that were planted on purpose |
| `TerminalTests` | The form for `add` and `edit`, in a terminal of its own, and that it never shows a secret |

`Tool.swift` and `TestSite.swift` are helpers.

The tests do not touch your saved accounts. Each test uses its own temporary folder. Do not run the tests twice at the same time: the leak
test also looks at new temporary files, and would find the fake secrets of the other run.

They also never touch the clipboard of this Mac. Each test has a private clipboard with its own name. Do the same in experiments, because the
person at the computer may have something on the real one.

## The test-only program

A test cannot approve a prompt. So there is a second program, `agent-keyring-fake`. It uses the same code (`KeyringCore`), but four parts are
replaced by those in `Sources/KeyringFakes`:

- the key: a normal software key in place of the Secure Enclave;
- the person: the answer to the prompt and what is typed into the form come from a settings file. `TerminalTests` use the real form;
- the clock: a test can move it forward, or make it look as if the Mac slept;
- the clipboard: a private one.

The test helper `Tool` starts it as a real process, with its own folder and settings file: `agent-keyring-fake --config <file> <command>`.

**Never install `agent-keyring-fake`, and never save a real account with it.** It opens its accounts without an approval, and its key lies
in a normal file next to them. Anybody who can read the folder can read the accounts.

The installed program is built without this code, and it has no setting that skips the approval. A test checks that the names from the
test code are not in it.

## The test site and the test browser

`TestSite` is a small web server inside the test process, on a free port of this Mac. It has made-up accounts and many versions of a sign-in page.
The first part of the path chooses the version, for example:

- `normal`: username and password first, then a one-time code in the same place, with a form that JavaScript takes over;
- `classic`: a plain HTML form without JavaScript;
- `late`: the page is visible before its scripts are ready;
- `getform`, `othersite`: a form that would put the password in the address, or send it to another site;
- `leaves`, `swaps`, `rewrites`: a page that moves away, changes the field, or changes the text during typing.

The site counts attempts and keeps every request. So a test can check not only the answer of the tool, but also that the site got the password
once, or never.

`TestBrowser` starts its own Chromium without a window, with an empty temporary profile and a free port. It never uses the browser on port
9333. It ends together with the tests.

To test a new kind of page, add a version to `TestSite.swift` and its name to the list of a test in `SignInTests.swift`.

## The leak test

`nothingLeaks` runs every command and nearly every way it can end, with known fake secrets. Then it searches for these secrets in:

- everything that the commands printed, and the raw answers of the background process;
- every file in the tool's folder, with file names, at several moments;
- new temporary files;
- the clipboard, after a value was pasted, after nobody pasted it, and after locking;
- the arguments and environment variables of the background process;
- the system log of macOS.

It finds a secret as plain text, and also in hex, base64 and URL-encoded form. It also checks that no text of a web page
comes out. The tests in `LeakSearch.swift` hide secrets on purpose, to show that the search can find them.

The test fails if it cannot read the system log. It also fails if the tool uses `NSLog`, because macOS hides that text from the test.

If you add a command or a result, add it to the leak test too.

## The attack tests

Each attack in `AttackTests` worked at some time, and was then fixed. Examples: moving the socket so that `lock` finds nothing, pausing the process while
the screen locks, closing the tab to get more password tries, a form that hides its real address, and a reason that ends its own quotation. Keep these
tests. If you find a new attack, first write a test that shows it, then fix it.

## What must be tested by hand

The tests cannot do these things, because they need a person, the real Secure Enclave, or a real lock. Check them after a change to
`SecureEnclaveKeys`, `SystemEvents`, `SessionProcess`, `ApprovalPrompt` or `Hardening`, with the installed program and a made-up account:

1. `agent-keyring doctor` shows only `ok`.
2. `add` asks for approval, and the account appears in `list`. Try it once with the fingerprint and once with the Mac password
   (**Use Password…**), and once with the lid closed, if you have a second screen.
3. `request` shows the right program and time in the prompt, and the reason in its own paragraph. Look at it with the fingerprint and with
   the Mac password. After the approval, `status` says that it is unlocked.
4. Press **Refuse**. The next `request` must wait.
5. Do not answer. After one minute the prompt closes, and the result is `no_answer`.
6. Unlock it, then lock the screen. After you come back, `status` says `Locked.` and `log` says why.
7. The same with real sleep, with a switch to another macOS user, and with a log out.
8. `login` works in a normal Chrome window. The tests use a browser without a window.
9. Save an account without a sign-in page. `copy` its password and paste it into a native app, an Electron app and a terminal. The text appears
   once, and a second paste some seconds later gives nothing. Then look at the clipboard history of Spotlight (macOS 26) and of any history
   app that you use: the value must not be there. If you use Universal Clipboard, paste on your iPhone
   too: nothing may come.
10. Save an app account, and make an app account of a website account. The prompt must say that agents can copy and read it.

The automatic tests only imitate these events. They send a test message in place of the screen lock, move the clock in place of sleep, and
send the signals of a log out.
