# Release Notes Since `builds/iSH-AOK_570`

37 commits. Linux programs can play and record sound through ALSA and the
microphone, and post iOS notifications. arm64 programs run faster, and the
terminal keeps its keyboard and sends what an xterm sends. Most of the sound and
notification work was contributed by Khabat Abdullah
([#679](https://github.com/emkey1/AOK-Workstation/pull/679),
[#680](https://github.com/emkey1/AOK-Workstation/pull/680),
[#681](https://github.com/emkey1/AOK-Workstation/pull/681)).

## Before you update

**Saved sessions from 570 will not restore.** An image is tied to the build that
saved it. The guest boots fresh, and the resume picker marks such an image "can't be
restored".

## New

### Sound and the microphone

- **ALSA works.** `/dev/snd` has a sound card now, so programs that use ALSA play
  and record with no setup: `aplay -l` lists it, `aplay` plays a file and `arecord`
  records one.
- **`/dev/mic` reads the microphone** as raw PCM, 48 kHz, 16-bit mono:
  `dd if=/dev/mic of=rec.raw bs=4096 count=100`. iOS asks for permission the first
  time a program opens it.
- **The Sound applet** (Workspace: the Launcher, Utilities → Status, or `ws-sound`)
  shows which programs have a sound device open, and anything recording in red, with
  Stop. It also has input and output level meters, an **Allow recording** switch, and
  one volume and mute for everything the guest plays.
- **Mono sound plays from both speakers at full volume.** A mono file came out of one
  speaker at half the level, and sometimes out of the earpiece.

[audio.md](../../opt/AOK/docs/audio.md) describes all of it.

### Notifications

- **`/dev/notification` posts an iOS notification.** Write one JSON object to it:
  `echo '{"title":"Build","body":"finished"}' > /dev/notification`. A sound, a delay
  and an id (a later write with the same id replaces the notification) are optional.
- **The Notifications applet** (`ws-notifications`) shows whether iOS allows
  notifications, and lists those sent since launch with the program that sent each.
  It has a Mute switch.
- **Notify When Done**, in a Terminal window's ☰ menu, sends one notification when
  the command running in that terminal finishes.

[notifications.md](../../opt/AOK/docs/notifications.md) has the details.

### The terminal

- **Settings → Keep Keyboard Hidden.** In a program that uses the mouse (htop, mc,
  vim with `mouse=a`) a tap is then only a click, and the keyboard stays down instead
  of covering what you clicked. A two-finger tap brings it up. Off by default.
- **Modified arrows, Home, End, Page Up/Down, Insert and F1–F12 send what an xterm
  sends**, with any mix of Shift, Option and Control. ⌃← and ⌃→ move by word, and
  tmux and vim tell every combination apart. Some combinations sent nothing, and ⌥F1
  to ⌥F4 sent a sequence no terminfo entry knows.
- **A swipe goes to programs that scroll themselves.** In vim or tmux with the mouse
  on, or in less and man, a swipe, trackpad or mouse wheel now scrolls the program
  instead of the terminal's own history.

These three follow upstream iSH's pull requests #2796, #2811 and #2827.

### Faster arm64 programs

- **Runs of instructions that programs execute together now run as one step**
  ("gadget stitching"). On an M4 iPad, 7-Zip's benchmark is 8% faster, `md5sum` 24%
  and `sha256sum` 18%. It is on by default. `/proc/ish/arm64_stitch` counts what it
  has done, and `echo stitch=0 > /proc/ish/arm64_jit_fuse` turns it off for anything
  translated afterwards ([proc-ish.md](../../opt/AOK/docs/proc-ish.md)).

### Workspace

- **A `ws-*` launcher brings its applet forward.** For an applet that keeps to one
  window (the Launcher, Music, the Browser, the Equalizer, Sound, Notifications),
  `ws-notifications` and the like did nothing visible when the window was behind
  another one. It now comes to the front, and the keyboard stays where it was.

## Fixed

- **`git add` no longer hangs in a `mount -t ios` folder**
  ([#682](https://github.com/emkey1/AOK-Workstation/issues/682)). It hung for good,
  and only force-quitting the app got out. Each file git had open kept iOS's
  coordinated read on it until it was closed, and git's own changes to a file it
  still had open waited for that read to end.
- **Tapping the terminal no longer puts the keyboard away.** With the keyboard up,
  about one tap in eight dismissed it. Every tap also stopped key repeat and threw
  away input that had not been sent yet.
- **A tap in a mouse program reaches it as a press and a release.** With the
  keyboard up only the release arrived, so a program that acts on the press missed
  the tap.
- **A crash when the keyboard moves, on iPads with Apple Intelligence and a
  hardware keyboard, should be gone.** iOS could end AOK-Workstation while the
  keyboard changed place: the crash reports show it from 564 to 570. With a
  hardware keyboard the terminal now shows its row of extra keys itself, so iOS no
  longer places the row where it failed. That placement could not be produced
  here, so 571's crash reports will confirm the fix.
- **On a Mac, Wayland programs get Tab, the arrows and Control keys.** Tab typed a
  9 and the arrows did nothing.

## Behind the scenes

- **The app builds on an Intel Mac** (Khabat Abdullah). dash and the Rust native
  programs used to stop the build there.
- **The release gate no longer reports a leg that did not finish as clean.** A
  leg that was killed, or stopped by a hung test, has no failure lines, and it was
  counted as passed. The one that showed it was `fuse_userns`, which hung instead
  of skipping when it could not open `/dev/fuse`. It skips now.

## Tested

The guest regression suite on all five roots on an M5 MacBook Pro, and on an M4
iPad Pro, booting each root on the iPad:

| Root | Tests | Failures on the Mac | Failures on the iPad |
|---|---|---|---|
| i386 Alpine | 468 | 0 | 0 |
| amd64 Alpine | 488 | 0 | 0 |
| arm64 Alpine | 406 | 0 | 0 |
| riscv64 Alpine | 397 | 0 | 0 |
| arm64 Devuan (glibc) | 406 | 0 | 0 |

On the Mac the rest of the release gate passed too: amd64 Devuan (glibc), 488 tests
with no failures; the six runs of the tests that need the emulator started another way
(compressed memory, swap, the memory guard, rename across filesystems, and the crypto
and pixman accelerators); and native mode, 115 checks. The end-to-end test passed 7 of
7 on an M5 MacBook Air. The 2017 iPad Pro (A10X, iOS 17) ran arm64 Devuan, i386 Alpine
and amd64 Alpine with no failures.

The amd64 Devuan run first stopped for good at `fuse_userns`. That root's `/dev/fuse`
could not be opened by an ordinary user, and the test hung where it should have
skipped. The test is fixed, the root's `/dev/fuse` now has the mode Linux gives it,
and the test passes there.
