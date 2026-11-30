# Release Notes Since `builds/iSH-AOK_567`

21 commits. **1.3 is on the App Store**
(https://apps.apple.com/app/aok-workstation/id1551507561), and this is 1.3.1, a
small release of fixes for it. On an iPhone, the first-launch account prompt now
shows its Create button. Suspend and Exit no longer crashes the app on the iPad. `/dev/clipboard` returns all of a text that is not plain ASCII. A failed
filesystem import or export no longer leaks memory. And Settings has **Leave a
Tip**, for anyone who wants to support the app.

## Before you update

**Saved sessions from 567 will not restore.** An image is tied to the build that
saved it. The guest boots fresh, and the resume picker marks such an image "can't be
restored".

## Leave a Tip

**Settings → Leave a Tip** offers three tips for the developer, as In-App Purchases
paid through your Apple Account. A tip unlocks nothing: every feature is free, with
or without one. The names and prices come from the App Store, in your language and
currency. Apple takes the payment, and AOK-Workstation receives nothing that
identifies you; the privacy policy has a new Tips section that says so.

The tips belong to the App Store version: a sideloaded build will most likely say
tips are not available.

## Fixes

- **Create Your Account shows its Create button on an iPhone.** The prompt a new
  native filesystem shows at first launch was an alert with two paragraphs and three
  fields, and with the keyboard up an iPhone showed only Skip: Create stayed out of
  sight until you scrolled the buttons, and in Chinese both were cut in half. It is
  now a sheet with Skip and Create in its bar, where the keyboard never covers them,
  and the keyboard waits until you tap a field so the explanation can be read first.
  A mistake, such as two different passwords or a name that can't be used, shows in
  red and leaves what you typed in place. **Settings → Add User…** uses the same sheet.
- **Suspend and Exit no longer crashes the app.** On the iPad, with Suspend to Disk
  on, touching and holding the save button and choosing Suspend and Exit crashed the
  app just after "Session suspended" appeared. That happened every time in 566 and 567.
  The session had already been saved, so the next launch resumed it, but iOS
  recorded a crash.
- **`/dev/clipboard` returns all of a non-ASCII text.** It counted the text's
  length in UTF-16 units and returned UTF-8 bytes, so text with accents, CJK or
  emoji lost its end: `héllo wörld` (13 bytes) read back as `héllo w` and half of
  the `ö`. Reading the clipboard just as it changed could also crash the app.
- **A failed filesystem import or export no longer leaks.** Any error inside one,
  such as importing a file that is not an archive, left the database, files and
  buffers it held open for the rest of the app's life (415 KB for one failed export).
- **Workspace shortcuts:** dropping a shortcut below the last row moves it to the
  last row, and no longer into a group that happens to be last.
- **LLM Chat:** an MCP server that answers a tool call with neither a result nor an
  error is reported to the model as "the server sent no reply".

## Behind the scenes

- **The repository is now `emkey1/AOK-Workstation`.** GitHub forwards the old
  `emkey1/ish-AOK` addresses, and the app's links (Report a Problem, the source, the
  privacy policy, the legal notice) use the new name. The old privacy policy address
  forwards too, for 567 and earlier.
- **Xcode Cloud's static analysis is clean**, so its Analyze action passes. The
  analyzer found the Suspend and Exit crash and the clipboard bug above; its other
  findings were checks that could not fail in practice (the Themes Import row, a
  File Provider identifier, two view controllers' calls to `super`).
- The release workflows run under the new repository name as well as the old one.

## Tested

The guest regression suite on all five roots, on an M5 MacBook Air and on an M4 iPad
Pro, booting each root on the iPad. Both machines ran the same tests as for 567, and
nothing failed on either:

| Root | Tests | Failures |
|---|---|---|
| i386 Alpine | 468 | 0 |
| amd64 Alpine | 488 | 0 |
| arm64 Alpine | 405 | 0 |
| riscv64 Alpine | 397 | 0 |
| arm64 Devuan (glibc) | 405 | 0 |

The end-to-end suite passed on the Mac (7 of 7).

Create Your Account and Add User were tried on an iPhone 17 simulator in English and
Russian and on an iPad Pro simulator in German: a mismatched password shows in red,
the account is created (uid 1000, in sudo, with a home and zsh), a Skip survives a
relaunch, and on the iPad the name field takes typing at once.
