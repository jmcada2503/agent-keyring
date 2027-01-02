# Security

What `agent-keyring` protects against, and what it does not. [How it works](how-it-works.md) explains the technical side.

## It does

- for website accounts: keep passwords, setup keys and codes out of the agent's conversation, output, logs, files, clipboard and command arguments;
- limit when they can be used: only after your approval, for at most an hour;
- type them only on the exact site saved with the account (scheme, host and port), only in the main page and not in a frame, the
  password only in a password field, and the code only in a one-time-code field or the field you chose;
- refuse forms that would put the password in the address or send it to another site;
- keep them encrypted on disk. Changed, swapped or forged account files are refused.

## It does not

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
