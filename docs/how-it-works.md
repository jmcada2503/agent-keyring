# How it works

This page is for developers. It explains the parts of `agent-keyring`, what happens during a request and a sign-in, and why it was made
this way. For what the tool can and cannot protect, see [Security](security.md).

## The parts

There is one program with two roles:

- **The command.** It starts, does one thing, prints the answer and ends. It never holds more than one account.
- **The background process.** `request` starts it from the same program file. It asks for your approval, keeps the accounts in memory for
  the hour, and does the sign-ins and copies. When it locks, it ends.

They talk through a Unix socket in the tool's private folder. The background process accepts only the same macOS user. It understands four
messages: `status`, `request`, `login` and `copy`. No answer has a place for a password, a username or a code.

### Source files

`Sources/agent-keyring` is the installed program: a few lines that start `KeyringCore` with the real Secure Enclave. In
`Sources/KeyringCore`:

| Files | Job |
|---|---|
| `App`, `AccountCommands`, `Output`, `Help`, `Errors`, `Doctor` | The commands, printing, all texts, result codes and exit codes, the setup check |
| `AccountForm`, `TerminalForm` | The form in the terminal where a person types an account |
| `SessionProcess`, `Socket` | The background process and its messages |
| `Session` | The unlocked hour and the failure limit |
| `ApprovalPrompt` | The text of the prompt, one prompt at a time, and the pause after a refusal |
| `SystemEvents` | Screen lock, sleep, log out, user switch |
| `Vault`, `SecureEnclaveKeys`, `Account`, `SecretBytes`, `PrivateFile` | Encryption, the key, saved accounts, memory that is overwritten, safe file access |
| `SignIn`, `PageScript`, `Browser`, `Origin`, `TOTP` | One sign-in: its steps, the code inside the page, the connection to the browser, comparing sites, one-time codes |
| `OncePaste` | One value on the clipboard, for one paste |
| `Program`, `Hardening`, `ProcessLock`, `CleanText`, `Log` | Finding programs, protecting the process, locks between processes, cleaning text from agents, the activity log |

`Sources/KeyringFakes` and `Sources/agent-keyring-fake` are only for tests. See [Development](development.md).

### Saved files

They are in `~/Library/Application Support/agent-keyring/`. Only your macOS user can open the folder and the files (0700 and 0600).

| File | Content |
|---|---|
| `accounts/<id>.json` | One account. The label is readable, the rest is encrypted. |
| `key` | The Secure Enclave key, in a form that only the Enclave of this Mac can use |
| `log`, `log.old` | Requests, sign-ins, copies, locks and account changes. Site addresses and labels are readable here. No secrets and no usernames. |
| `used-codes` | For each label, the time step of the last one-time code. Not the code. |
| `refusals` | When the last prompt was refused or not answered |
| `socket`, `session.lock`, `prompt.lock` | The socket, and locks that allow only one background process and one prompt at a time |

## The life of a request

```mermaid
sequenceDiagram
    participant A as Agent
    participant C as Command
    participant B as Background process
    participant M as macOS and Secure Enclave
    A->>C: request with a reason
    C->>B: start it, if it is not running
    C->>B: request
    B->>M: ask for a fingerprint or the Mac password
    M-->>B: approved, the key can be used
    B->>B: decrypt all accounts, start the hour
    B-->>C: unlocked, minutes left
    C-->>A: one line of output
```

1. The command starts the background process with no environment variables, no open files and no terminal.
2. The background process finds out who asked. It walks up from the process on the other end of the socket, and skips shells. The result is
   a name such as `claude (in iTerm2)`. A program can choose its own file name, so this is only a hint.
3. It cleans the reason and the program name. It keeps only letters, digits, spaces and simple punctuation, and at most 120 characters. It
   removes invisible characters, double quotation marks, and letters that are known to look like them. The prompt says first what you
   approve, then who asks, and last what the agent wrote. The program name and the reason are in quotation marks. So it is hard to make
   them look like a part of the prompt itself, and they cannot push out of view what you approve.
4. It refuses if a prompt is already open, if the pause after a refusal is not over, or if the saved key works without an approval. Such
   a key can only come from another program.
5. macOS shows the prompt for up to one minute. Unlocking the Mac a moment ago does not count as an approval.
6. After the approval, it decrypts all accounts. If one is damaged, it opens none. Then it gives the approval back, so that it cannot use
   the key again.
7. If the request fails, the background process ends. Only if another prompt is still open, it stays.

The prompt looks like this:

```text
"agent-keyring" is trying to let agents use ALL your saved test accounts for 60 minutes.
Asked by “claude (in iTerm2)”.

The agent wrote:
“Check the admin page on example.com”.
```

An agent can ask for less time with `--minutes`. Using the tool, or asking again, does not make the time longer. After a refusal, or if nobody
answers, the next prompt must wait one minute. `add`, `edit` and `remove` always ask for approval, also while the tool is unlocked.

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

## The life of a sign-in

```mermaid
sequenceDiagram
    participant B as Background process
    participant W as Browser tab
    participant S as Website
    B->>W: find a tab with the form, or open the saved page
    B->>W: wait until the form is ready
    B->>W: type username and password, submit
    W->>S: the form
    S-->>W: the code step
    B->>W: type the one-time code, submit
    W->>S: the code
    S-->>W: the signed-in page
    B->>W: is the form gone?
```

The tool talks to the browser with the Chrome DevTools Protocol. It connects only to `127.0.0.1`, uses no proxy and follows no redirect.

1. It looks through the open tabs of the exact site for a password field. If there is none, it opens the saved page in a new tab.
2. It waits up to 20 seconds for a form that is ready. If the site shows a finished page without a password field for 8 seconds, the
   result is `no_form`.
3. It counts the attempt before it types. So an agent cannot get more tries by closing the tab. A success sets the count back to zero. If
   the username and password were never typed because the right fields were not there, the attempt does not count. Any other failure
   counts, and after two in a row the account is blocked until the tool is locked and unlocked again.
4. It types the username and password and submits.
5. If the site asks for a code, it calculates one and types it. A code is never used twice for the same label, and never in its last 5 seconds. So
   the tool sometimes waits for the next one.
6. It decides the result from yes-or-no facts: is there a password field, is there a code field, has the page finished loading, is there a
   new error message. If the form is gone and stays away, the sign-in worked. If the form comes back, or a new message appears next
   to it, the site refused. If nothing is clear after 30 seconds, it says so. It never sends the same step twice.

Only these facts and the address of the page leave the page. The answer to the agent has the site and the path, but not the query or the
fragment, because these can hold tokens. Error texts from the browser are dropped, because they can hold text from the page.

## The life of a copy

An account with an empty sign-in page is an account of an app. `copy` works only for such an account, and `login` only for the others.

1. The background process puts a **promise** on the clipboard: other programs see that there is a text, but not the text. It is for this Mac only
   (`currentHostOnly`), and has the marks `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`, which ask clipboard history
   apps to leave it out.
2. When a program reads the text, macOS asks the background process for it. Looking only at the kinds of data on the clipboard does not count as
   reading.
3. One second later, the process clears the clipboard. It cannot do it at once. For one paste, Chromium reads the clipboard twice, and
   [drops the paste if the clipboard changed in between](https://github.com/chromium/chromium/blob/main/third_party/blink/renderer/core/editing/commands/clipboard_commands.cc).
   Apps made with Electron contain the same engine.
4. If nobody reads the text, the process clears the clipboard after 30 seconds, and a code as soon as it expires. It also does so when it
   locks. If the process is killed before anybody read it, the promise is worth nothing. Only if it is killed by force in the second after
   a paste, the value stays.

Before it clears, it checks the change counter of the clipboard. If another program has written there, it does nothing. What was on the
clipboard before the copy is lost.

A code is never given twice for the same saved account, and never in its last 5 seconds. So `copy` sometimes waits for the next one.

When you save an account of an app, the approval prompt says: `save an app account. Agents can copy and read its username, password and codes.`
If you see this for a website, refuse it: the sign-in page is missing.

macOS can show an alert when a program reads the clipboard although nobody pasted. That concerns the reading program. The tool only
writes.

## Encryption

- The main key is a P-256 key inside the Secure Enclave. Its private half never leaves the chip. macOS lets the key work only while the Mac is
  unlocked, only on this Mac, and only after a fingerprint or the Mac password (`userPresence`).
- A key made by an older version accepts only a fingerprint (`biometryCurrentSet`), and an update does not change it. After the Mac password,
  the result is then `key_refused`. The accounts were not changed, so try again with the fingerprint. If that fails too, this version cannot
  use the key, for example because the fingerprints changed. To start with an empty list, move the whole folder to another place, keep it,
  and run `agent-keyring add`. Nothing is lost: if you put the folder back, everything is as before.
- Each time an account is saved, the tool makes a new, temporary P-256 key. Two shared secrets are calculated: one from the temporary key and
  the Enclave key, and one from the Enclave key with itself. HKDF-SHA256 makes one key from both, and AES-256-GCM encrypts the account with
  it.
- The first secret makes the encryption key different for each save. The second one can be calculated only with the Enclave's private half,
  so also **saving** needs an approval. Without it, a program that knows the public half could write an account file that this tool accepts.
- The label and the ID are part of what is checked. If somebody changes a label, or swaps the content of two files, the file is refused.
- An old but unchanged file is still valid. This is why a removed account can be put back.

## How typing is kept safe

The code that types is one function in `PageScript`. It runs inside the page in an isolated world: it sees the same fields as the page, but the
page's scripts cannot see or change the function. (They can see what is typed into the fields, as on every website.)

Before typing:

- The browser must say that the main page is on the exact saved site. The function checks the site again inside the page. It does
  nothing in a frame.
- There must be exactly one fitting password field, one username field in the same form, and a submit button. Fields for a **new** password
  are never used. If the page has several possible fields, nothing is typed.

During and after typing:

- The field must still have the focus and the right type. After typing, each field must hold exactly the right text.
- The function presses the form's own submit button. If the browser itself would send the form with GET, or to another site, it is stopped.
- If something is wrong, the fields are cleared.
- If the tool ends in the middle, for example because the screen was locked, the function in the page notices within a few seconds that
  nobody asks any more, and clears the fields itself.

## What makes it lock

"Lock" means: overwrite the accounts in memory, remove a copied value from the clipboard, delete the socket, and end the process.

| Cause | How it is noticed |
|---|---|
| The time is up | The clock is checked at each use and every second. It also counts while the Mac sleeps, and changing the date does not change it. |
| `lock` command | It looks for the background process in the list of running programs and ends it, if necessary by force. So moving or blocking the socket does not help. |
| Screen lock | A message from macOS, and a check every second |
| Sleep | A message from macOS before it sleeps. If that does not come, the difference between two clocks shows later that the Mac slept. |
| Log out, user switch | The signals that end a process, and a check every second |
| `add`, `edit`, `remove` | These commands lock after they change something. |
| Another program paused the process | A gap of more than 5 seconds between two checks. Otherwise it could miss a screen lock. |

A background process that was never unlocked ends after about two minutes.

## Why it was made this way

**Why a fingerprint or the Mac password?** So that it works on Macs without Touch ID, with a closed lid, and after you change your fingerprints.
If Touch ID is missing or turned off after too many wrong tries, macOS asks for the password right away. The price is that anybody who knows
the Mac password can open the accounts. macOS asks for it in its own window, and the tool never sees it. If you allowed an Apple Watch to
approve requests on this Mac, macOS may offer that too.

**Why a form in the terminal?** The person is already there. It opens only in a real terminal, which agents normally do not have. An agent that
makes its own terminal could fill it in. So `edit` never shows the saved username, password or setup key; leaving them empty keeps them. To
change or remove the site, all of them must be entered again, and for a new code field, the setup key. While a secret is typed, secure
keyboard entry of macOS is on, as in every password field. The form uses the terminal's second screen, so nothing of it stays in the
scrollback.

**Why not the macOS keychain?** The part of the keychain that can demand an approval for each item is open only to programs with a signing
identity from Apple, and this tool is built on your own Mac without one. The older kind of keychain is protected by your login password and is
normally open while you are logged in. The tool therefore uses the Secure Enclave directly and keeps its own encrypted files.

**Why a background process?** Something must hold the accounts between two commands. The other choices are an approval for each sign-in, or
readable secrets on disk. The process ends when it locks, because ending is the only sure way to get rid of every copy in memory.

**Why does one approval cover all accounts?** The tool cannot tell two agents of the same macOS user apart. An approval for one account or one
agent would look safer than it is. The prompt says "ALL your saved test accounts" for this reason.

**Why the hardened runtime?** An agent runs as the same macOS user as the tool. Without the hardened runtime, it could attach a debugger or
load its own code into the process, and read the secrets from memory. `build.sh` stops with an error if the signature does not have it.

**Why does the program start itself again without environment variables?** Some system libraries write debug output when a certain variable is
set. The agent controls the variables, so the tool removes them all before it does anything else. It also turns off core dumps, and closes the
channel through which a parent program could get its memory after a crash.

**Why not the browser's own typing command, `Input.insertText`?** It types into whatever has the focus when it arrives. That can be
another page by then. The tool uses `document.execCommand('insertText')` inside the page. It makes the same trusted input events as a keyboard, and it
is tied to the document that was checked.

**Why the clipboard only for apps?** An agent can read the clipboard, and so can other programs. For a website there is a better way: the tool
types into the page, and the agent gets nothing. For other apps the clipboard is the simple way that works everywhere. So an account is for
a website or for an app, never for both, and a website account cannot become an app account without its username, password and setup key.
The approval before the form cannot know what the person will change. So if a website account becomes an app account, the tool asks once more,
and that prompt says that agents can then copy and read it.

**Why only the exact site, but any path?** Browsers separate websites by scheme, host and port, so everything on one such site can already
read the same pages. A check of the path would add no protection. A looser rule, such as "any subdomain", could send a password to a site that
belongs to somebody else.

**Why one attempt, and a limit of two failures?** Many sites lock an account after a few wrong tries. The tool never tries again by itself.

**Why root for the installed file?** Otherwise any program of yours could replace it with a copy that keeps what you type.
