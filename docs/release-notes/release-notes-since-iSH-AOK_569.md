# Release Notes Since `builds/iSH-AOK_568`

8 commits. 569 is 1.3.1 again: it replaces 568 as the App Store
version's build, with one change to the App Store and TestFlight versions. The
builds here on GitHub behave as 568's did. Everything in
[568's notes](release-notes-since-iSH-AOK_568.md) applies to 569 too.

## Before you update

**Saved sessions from 568 will not restore.** An image is tied to the build that
saved it. The guest boots fresh, and the resume picker marks such an image "can't be
restored".

## Changes

- **The App Store and TestFlight versions refuse port 62078.** Port 62078 is
  lockdown, the service through which an iPhone or iPad installs apps, debugs and
  pairs. Connecting to it from any program, at any address, now fails with
  "Operation not permitted" (`EPERM`), and `dmesg` says why. Tools that drive a
  device through it (libimobiledevice, pymobiledevice3 and the like) therefore
  cannot reach one from the App Store version. Nothing else on the network is
  affected, and the GitHub builds, which are for sideloading, leave the port
  open. [networking.md](../../opt/AOK/docs/networking.md) has the details.

## Behind the scenes

- **AOK-Workstation is on the App Store in the EU.** It had been missing from all
  27 EU countries since 1.3 was released, because the developer account had not
  yet declared a trader status under the EU's Digital Services Act. That was
  declared on 30 November. France stays off, as before.
- The refusal is a build setting, `AOK_REFUSE_LOCKDOWN` in `app/Project.xcconfig`:
  on for Release, which App Store and TestFlight builds are archived from, and
  off for Debug. The GitHub IPA workflows turn it off. The command-line `ish`
  turns it on with `ISH_REFUSE_LOCKDOWN=1`, for testing.

## Tested

The guest regression suite on all five roots, on an M5 MacBook Air and on an M4 iPad
Pro, booting each root on the iPad, with the refusal on in both. Both machines ran
the same tests as for 568, and nothing failed on either:

| Root | Tests | Failures |
|---|---|---|
| i386 Alpine | 468 | 0 |
| amd64 Alpine | 488 | 0 |
| arm64 Alpine | 405 | 0 |
| riscv64 Alpine | 397 | 0 |
| arm64 Devuan (glibc) | 405 | 0 |

On the Mac, `getrusage_group` failed once on Devuan while all five roots ran at
once, and passed three times out of three on its own: a known effect of load on
that test.

The refusal itself was tested against real listeners. On the Mac, with it on, every
route to port 62078 (TCP over IPv4, IPv6 and IPv4-mapped addresses, UDP
`sendto` and `sendmsg`) failed with `EPERM` on all four guest architectures and in
native zsh, while port 62079 still connected; with it off, both connected. On the
iPad, 568 reached the Mac's 62078 and 62079 over the cable from a guest's `nc` and
from native zsh, and 569 with the refusal on was refused 62078 by both, with the
reason in `dmesg`, and still reached 62079.
