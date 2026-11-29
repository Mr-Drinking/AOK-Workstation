# If App Review rejects AOK-Workstation under 2.5.2

Written 2026-11-29, nothing sent. It was prompted by Apple removing Open Minis
on about 2026-11-28 ([its announcement](https://x.com/OpenMinis/status/2126489043508859380),
[Tao of Mac](https://taoofmac.com/space/blog/2026/11/28/1108),
[iThinkDifferent](https://www.ithinkdiff.com/open-minis-removed-app-store/)).
Open Minis was an AI agent with a shell, running Alpine on its own arm64 fork of
iSH. Its developer says Apple cited executable code; the guideline is
presumably 2.5.2. A guide that used its shell to install SideStore went round
the day before, and is the likeliest trigger. Apple also shut its TestFlight.
AOK-Workstation matches that profile closely: an iSH fork, arm64 Alpine and
Devuan, `apk`/`apt`, and a chat agent with a `run_shell` tool
(app/LLMChatTools.m). The assessment already ranks 2.5.2 as the most likely
rejection ([app_store_assessment.md](app_store_assessment.md)).

**Decided 2026-11-29 (maintainer):** keep emulation. If a fallback is needed,
offer **bundled-only emulation**: the App Store build's emulator runs only the
programs the app ships, and nothing else. This option was preferred over two
others. Dropping emulation altogether loses too much. A signed package repository of
our own reads as code that adds features outside review, which is the
heart of 2.5.2. It would also need 4.7's index and age gate and invite 3.2.2(i).

## The order of steps

1. **Rejection:** reply in App Store Connect's Resolution Center with text A,
   adapted to what Apple actually wrote.
2. **If Apple stands by it:** build and test the bundled-only App Store build
   (below) *first*, then appeal to the App Review Board with text B. That way a
   yes can be submitted within a day.
3. **If the Board wants the restricted build:** submit it, with the review
   notes' section 2 rewritten to describe it.

What not to say to Apple:
- Nothing about Open Minis or any other app's removal.
- Do not claim the full build cannot be used to sideload. That is untested,
  and its arm64 guest may well run those tools. The restricted build can say
  it, because it refuses them.
- Name precedents only as iSH Shell, the project AOK-Workstation comes from,
  and only as a fact, not a complaint.

## A. Resolution Center reply

Plain text, as the field shows no Markdown. Fill in the bracketed parts.

```
Thank you for reviewing AOK-Workstation. We would like to explain how the app handles code, in case it changes the assessment under guideline 2.5.2. [If Apple named a feature or quoted something, answer that first, here.]

AOK-Workstation does not download, install or execute code that changes its features or functionality:

- All of its iOS code is in the signed binary. Nothing is downloaded, loaded or linked at runtime.
- It requests no executable memory: no MAP_JIT, no JIT entitlement, and no call anywhere that makes a page executable. Its default environment, AOK-Workstation Native, is about 140 commands compiled into that binary.
- Optional filesystem images hold programs for an emulated processor. The emulator reads them as data and dispatches to routines already compiled into the app; it never generates machine code. They do not change what the app is: a command-line environment, the same design as iSH Shell (id1436902243), the project AOK-Workstation comes from, on the App Store since 2020.

If a particular feature prompted this decision, could you tell us which one? We would rather change it than lose the app.
```

## B. App Review Board appeal

```
AOK-Workstation [version and build] was [rejected / removed] under guideline 2.5.2 on [date]. [Quote Apple's reason in one line.]

AOK-Workstation is a Unix-style command-line environment. All of its iOS code is in the signed binary, and it requests no executable memory: no MAP_JIT, no JIT entitlement, no call that makes a page executable. Its default environment is about 140 commands compiled into that binary. Optional filesystem images hold programs for an emulated processor, which the emulator reads as data and runs by dispatching to routines already in the app. This is the design iSH Shell (id1436902243) has had on the App Store since 2020.

If the Board's concern is that the app can run software a user downloads, we will ship the App Store version with its emulator restricted to programs included in the app: an SSH server and the PSCAL language tools. It would refuse to run any other program, to load any other code, and to make any other memory executable, and new programs would reach users only in app updates that go through App Review. The default environment of compiled-in commands would be unchanged. That version is built and tested, and we can submit it as soon as you reply. [Send this sentence only once it is true.]

Thank you for considering this.
```

## The fallback: bundled-only emulation

Not built. My estimate, not scoped: about a week with tests.

### What still runs, and what stops

| Still runs | Stops |
|---|---|
| Every native program (`/AOK/native`), unchanged | Alpine, Devuan and every other root, and Settings > Filesystems' catalogue and Install from URL |
| sshd, sshd-session and sshd-auth, from `tools/guest-sshd-aarch64.tar.lzma` (kernel/guest_sshd.c) | The native root's apt companion, and PSCAL through apt |
| PSCAL's static aarch64 binaries, bundled the way sshd is (the PSCAL rootfs series; [pscal_native_plan.md](pscal_native_plan.md) route 1) | Foreign exec of other roots' programs (kernel/foreign_exec.c) |
| Scripts, run by a native shell or a bundled interpreter; they are data to it | Anything built, downloaded or copied in by the user, including an edited copy of a bundled program |
| | Guest programs that generate code (V8, Java, LuaJIT), except in their no-JIT modes |

`/AOK/bundled`'s pixman, wl-release-guard and wayvnc only serve the distros,
so they stop being useful there, whether or not they stay allowed.

### Where the gate goes

The JIT already refuses to run a guest page without `P_EXEC`
(jit/jit.c:1678-1710, emu/memory.c:1370). So the kernel only has to never grant
`P_EXEC` to anything that is not a bundled program:

- **exec**: `elf_exec` and `load_entry` (kernel/exec.c:993, :478) refuse an ELF
  that is not allowed. That covers the program, its `PT_INTERP`, and a `#!`
  interpreter (`format_exec`).
- **executable mappings**: `mmap_common_guest` and mprotect (kernel/mmap.c,
  the `P_EXEC` grants near :714 and :1491) grant `P_EXEC` only to a file mapping of
  an allowed file, never to anonymous memory. `READ_IMPLIES_EXEC` is refused
  outright, so the brk path (:2372) never makes the heap executable either.
  That closes `ld.so ./program`, `LD_PRELOAD` and `dlopen` of anything else.
- **writes into running code**: `PTRACE_POKETEXT`/`POKEDATA` (kernel/ptrace.c:2179),
  `process_vm_writev` (kernel/calls.c) and `/proc/<pid>/mem` are refused on
  executable pages.

### How a file is recognised: two ways

1. **Run them from `/AOK`, embedded in the app.** fs/aok.c serves embedded files
   from the signed app, and an embedded file maps as a private copy
   (opt/AOK/docs/00-overview.md). So the rule becomes "executable pages come only
   from `/AOK`", with no hashing, no keys and nothing the guest can modify.
   Today sshd is unpacked into the root, because sshd checks the ownership and mode
   of what it execs and so a user can replace it (kernel/guest_sshd.c's header).
   Restricted mode needs neither. The cost is the size: 21 MB of static
   ELF uncompressed in the app, against 2.5 MB as the LZMA tar. Alternatively, fs/aok.c could
   unpack the tar into memory, read-only, the first time it's used.
2. **A SHA-256 allow-list compiled in**, generated from the archive at build
   time. The catch: `load_entry` maps read-only segments straight from the file,
   so a write to the file after the check could change pages already mapped.
   Restricted mode would have to copy executable segments and hash the copy, or
   refuse writes to an allowed file while it is mapped.

**Preferred: 1.** It is simpler to get right, and the statement to Apple is the
strongest one available: the emulator runs only files sealed inside the app's
signed bundle.

### The build

- **A compile-time switch, App Store builds only.** Every other build stays as it is.
  Check whether Release feeds TestFlight and sideloaded IPAs as well as the App
  Store; if it does, the App Store build needs its own configuration or an Xcode
  Cloud flag. A switch the user can flip at runtime is out: 2.5.19 forbids hidden features.
- **The interface:** Settings > Filesystems shows only the native root. The apt
  stub says what this build does. The catalogue and Install from URL are not shown.
- **`uname -v` names the mode**, as it names `gret=ldar`, so a report from the
  field says which build it came from.

### Tests

Run each negative case on an unrestricted build too. It must succeed there, so
a refusal shows the gate is working, and not that the probe is broken:

- **Must work:** an ssh login to the native root; each PSCAL frontend; a zsh
  and a dash script.
- **Must be refused:**
  - exec of a copied or edited sshd
  - `ld.so ./program`
  - an `LD_PRELOAD` or `dlopen` of an unlisted library
  - `mmap` with `PROT_EXEC` of an unlisted file, and of anonymous memory
  - an `mprotect` that adds `PROT_EXEC`
  - `PTRACE_POKETEXT` into a running sshd
  - a write to `/proc/<pid>/mem`
  - a static ELF fetched with curl
  - a `#!` line naming an unlisted interpreter
  - `personality(READ_IMPLIES_EXEC)` followed by exec.
