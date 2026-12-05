# Gadget stitching: a hot run of gadgets as one gadget

Started 2026-12-04. Status: **on by default** since step 5's first form,
forwarding between adjacent bodies (2026-12-04). It is correct on the arm64
suite and on its own test, and on the Mac CLI it is 5-10% faster than the pairs
alone on 7-Zip, Python, gzip and the digests, and flat on gcc (see
"Forwarding inside a stitched gadget"). On the M4 iPad, in an Xcode build, it
is 8.3% faster on 7-Zip, 15-24% on three of the five digests and 1-6% on
Python (2026-12-05). The A10X is not timed yet.
docs/TODO.md has the entry.

## The idea

A guest instruction under the gadget JIT costs a dispatch plus the gadget's body.
The fused pairs (jit/guest-arm64/frag.h, pairs.h; 993c2bb77) already make two
gadgets that always run together into one: the first body, the second, one
dispatch. Stitching takes that from two bodies to N. A stitched gadget is a run
of bodies, all but the last with `last` 0, the last with `last` 1, then the one
dispatch. It is chosen from profiles and assembled into the app, so nothing
executable is made at run time. app_store_assessment.md's claim (no `MAP_JIT`,
no page made executable) stays true.

The prompt was Open Minis' "AOJIT" (announced 2026-10-08): JIT output for hot
code recorded on a Mac and shipped compiled into the app, about 2.5x on agent
tasks on an iPhone. That is keyed on guest code. Stitching is keyed on the
**gadget sequence**. Each body still reads its operands (register slots,
immediates, addresses) from the stream, so one stitched gadget serves every
block that translates to the same sequence, in any build of any program. The
measurements below are about what that key buys and what it does not.

## Measured 2026-12-04

MBP5, build-o2 at 97d03ab82, arm64 guest. Profiles come from
`tools/jitprof-stitch-workloads.sh`, 21 workloads in three roots:
- **A:** Alpine 3.24.0 (musl).
- **P:** Alpine 3.24.2: the same programs a point release later (Python 3.14.5
  → 3.14.7; busybox and cc1 rebuilt; musl's loader unchanged).
- **D:** Devuan (glibc).

The analysis is `tools/jitprof-stitch.py --frag`. Every share is of the
dispatches the blocks would take with no fusion at all.

A **run** is a maximal stretch of a block's gadgets that all have a body in
frag.h, with a block-ending gadget allowed only last. The **ceiling** stitches
every run. A **table** is the K runs that save the most beyond the pairs. A run
is stitched if its sequence is in the table, or with `--frag`, piece by piece
from table entries.

### 1. Trained on the program it serves, stitching reaches the ceiling, about twice what pairs remove. Trained on other programs, it barely beats pairs.

15 profiles (A and D), K = 4096:

| profile | pairs today | ceiling | table includes it | table without it | table from the other distro |
|---|---|---|---|---|---|
| a-py (pybench) | 33.1 | 64.3 | 63.8 | 37.7 | 37.3 |
| a-7z (`7z b`) | 35.6 | 74.9 | 74.7 | 37.0 | 36.8 |
| a-gcc (8 files, -O2) | 29.2 | 61.0 | 49.9 | 39.8 | 39.1 |
| a-gzip (busybox) | 22.0 | 57.5 | 57.4 | 39.5 | 26.7 |
| a-ssl (openssl speed) | 31.9 | 70.0 | 69.3 | 61.3 | 61.2 |
| a-dig (busybox digests) | 23.2 | 64.4 | 64.3 | 46.2 | 27.9 |
| a-node (JSON) | 28.1 | 65.5 | 63.6 | 35.2 | 34.2 |
| a-sh (ash loop, awk, sort) | 27.6 | 59.2 | 58.5 | 44.0 | 34.8 |
| d-gcc | 30.6 | 63.0 | 51.7 | 40.7 | 41.3 |
| d-gzip (GNU) | 12.9 | 65.4 | 65.4 | 16.5 | 15.8 |
| d-ssl | 34.1 | 69.9 | 69.1 | 62.7 | 62.8 |
| d-dig (coreutils, b2sum) | 27.0 | 69.0 | 68.9 | 32.8 | 28.9 |
| d-sql (sqlite3) | 31.6 | 66.4 | 65.9 | 40.6 | 39.9 |
| d-perl | 32.8 | 66.3 | 65.6 | 43.3 | 41.1 |
| d-awk (gawk, sort) | 29.8 | 59.9 | 59.9 | 39.2 | 38.4 |

Notes on the table:
- **openssl is the exception.** Its hot code is perlasm assembly, the same in
  every build, so a table that never saw it still removes 61–63%.
- **gcc needs a larger K.** Its code is broad (1.7 million blocks ran), and
  K = 4096 reaches 50–52% of a 61–63% ceiling.

This confirms (5) of the "after the fused pairs" TODO entry (2026-10-12): longer
fusions are particular to the program.

### 2. A table survives the program's own upgrades

12 profiles (A and P). Each P profile is scored against a table trained only on
the A profiles, which include the older build of the same program. The table
trained on all 12 is shown in brackets:

| profile | pairs | ceiling | K=1024, from A | K=4096, from A |
|---|---|---|---|---|
| p-py | 33.1 | 64.4 | 60.9 (61.4) | 63.3 (64.2) |
| p-7z | 35.6 | 74.9 | 73.9 (73.8) | 74.9 (74.9) |
| p-gcc | 29.2 | 61.0 | 42.7 (42.7) | 56.2 (56.2) |
| p-gzip | 22.0 | 57.5 | 57.4 (57.4) | 57.4 (57.4) |
| p-dig | 23.2 | 64.4 | 64.2 (64.1) | 64.4 (64.4) |
| p-sh | 27.6 | 59.2 | 57.1 (57.0) | 58.9 (59.1) |

### 3. Why: gadget keys survive a rebuild, guest-code keys do not

`tools/jitprof-key-survival.py OLD NEW` reports the share of NEW's executed guest
instructions that are in blocks whose key also occurs in OLD. Keyed on guest
instruction words, as an ahead-of-time cache of guest code must be; keyed on the
gadget sequence, as a stitch table is:

| OLD → NEW | guest code | gadget sequence |
|---|---|---|
| Python 3.14.5 → 3.14.7 | 39.6% | 97.4% |
| busybox ash, awk, sort (rebuilt) | 82.7% | 99.2% |
| busybox gzip | 93.9% | 100.0% |
| busybox digests | 99.1% | 100.0% |
| cc1 15.2.0 (rebuilt) | 93.6% | 100.0% |
| 7-Zip 26.01 (apparently the same build) | 100.0% | 100.0% |
| gcc, Alpine → Devuan | 5.0% | 45.6% |
| gzip, busybox → GNU | 0.3% | 16.4% |
| openssl 3.5.7 → 3.5.6 | 77.6% | 81.1% |
| digests, busybox → coreutils | 0.0% | 7.7% |

A point release moves code, so every PC-relative instruction changes its bytes.
It barely changes which instructions run in which order. Operands are
parameters, so a register-allocation change does not change the key either.

### 4. Size

Estimated from the gadgets' symbol spacing, less a 20-byte dispatch per body:
the 15-profile table is about 173 KiB at K = 256, 453 KiB at K = 1024 and
1.45 MiB at K = 4096. Its runs average 18.4, 10.0 and 7.3 gadgets; the longest
is 897.

## What it means

- **Train on the programs that matter, from both distros.** The table ships
  with each app release, built from fresh profiles of the programs AOK users
  run: Python, gcc, busybox and coreutils, sqlite, perl, node, git, openssl,
  apk/apt. Point upgrades of those programs keep their coverage (§2, §3). A
  program the table never saw keeps the pairs it has today (§1).
- **Likely gain: about what the pairs gave, again.** Pairs removed about a
  third of the dispatches, and their measured gain was 0.6–28.5% on the M4 and
  2.7–11.9% on the A10X (993c2bb77). Stitching a covered program removes about
  half of the dispatches the pairs leave. So expect the same order of gain
  again on covered code. That is single digits to low tens of percent, not
  AOJIT's 2.5x: a dispatch is about a third of an instruction (~1.0 ns of a
  dependent add's 2.3 ns on the A10X), and the body is the rest. This is an
  estimate to be measured, not a result: on these cores fewer instructions
  is not less time, and only builds alternated on the M4 and the A10X count.
- **What reaches past the dispatch.** A stitched gadget knows, when it is
  assembled, where every body's parameters are. That opens two levers the pairs
  do not have; see the prototype's steps 4 and 5.

## The prototype as built (2026-12-04)

Steps 1-3 of the plan below; step 5's first form is the next section.

**Files.**
- `jit/guest-arm64/stitch.tab`: the table, the 1024 runs that save the most
  across the 21 profiles of §1-2 (`jitprof-stitch.py --emit 1024`).
- `jit/guest-arm64/stitch-test.tab`: the runs tests/manual/arm64/stitch_run.c
  makes (28; 39 since step 5), from a profile of the test (`jitprof-stitch.py --test-runs`), so the
  test tests stitched gadgets whatever the profiles chose.
- `tools/gen-stitch.py` builds both into `stitch.inc` (assembler, included at
  the end of control.S: per entry `.gadget stitch_<i>`, its bodies from frag.h
  by way of pairs.h's `F_` lines, then their stubs) and `stitch.h` (what gen.c
  matches: per entry its gadget and its run, per element the words its step
  takes). Both are generated and checked in, like pairs.h.

**Translator** (jit/gen.c, `arm64_block_fuse`, called from gen_end). With the
`stitch` bit on, each step's place in the stream is recorded as it is made,
instead of the step-by-step pairing. At the block's end:
1. Left to right, the longest run the table has is stitched. The lookup is a
   trie over gadget words (since step 5, with each step's forwarding choice),
   built at first use. A run is taken only if every
   element's step is its gadget and exactly NP_ parameters, because a body
   falls through with `_ip` at the next one's parameters.
2. What is left is paired as `jit_pair_fuse` pairs it, forwarding included.
3. The stream is closed up in place, and `jump_ip` moves with it.

Other rules:
- A step that put nothing (NOP, BTI) neither ends a run nor joins a pair.
- `single_step` turns the pass off.
- `/proc/ish/arm64_stitch` gives the table's size, the blocks with a stitched
  gadget, the stitched gadgets made, and the steps they took in.

**Correctness.**
- `tests/manual/arm64/stitch_run.c`:
  - 19 value cases (each family, a 48-instruction run, and a conditional
    branch, call, return or indirect branch as the last body), each checked
    against the same instructions with a separator after every one;
  - 8 fault cases (in the first, a middle and the last body, a store, ldp,
    a register offset, ten bodies deep, and a pre-index writeback), each run
    twice;
  - each case's first translation must make its stitched gadget, whole.
- **Controls:**
  - against a build without stitch-test.tab: 27 cases "not stitched";
  - with `stitch=0`: values only, and they pass;
  - with the test's long runs assembled from wrong bodies (add as sub): 32
    failures, among them the state seen at the fault ten bodies in.
- **The arm64 suite with the bit on** (1024 entries): Alpine 3.24.2 and
  Devuan, 396 PASS each.
- **Workload outputs identical with the bit off and on.** Alpine: busybox
  digests and gzip, gcc's object file, Python, openssl, 7-Zip, node. Devuan:
  coreutils digests and b2sum, GNU gzip -n, perl, gawk, sort, sqlite3, gcc,
  Python.

**Cost.**
- 711 KiB of code for 1052 entries. That is bodies and their stubs; §4's
  estimate left the stubs out.
- About 100 KiB of tables, plus a 512 KiB hash table made at the first block.
- The generated files are 800 KB and 410 KB. control.S and gen.c rebuild in
  about 6 s on MBP5.

**Timing, first: not a win, so the bit shipped off.** Mac CLI, MBP5,
build-o2, alpine-arm64-test, wall times. `stitch=0` and `stitch=1` were
alternated in one binary, 4 rounds; medians:

| workload | stitch off | stitch on | |
|---|---|---|---|
| 7-Zip (`7z b 1 -mmt1 -md22`) | 20.98 s | 22.91 s | 9% slower |
| busybox digests | 2.44 | 2.35 | 4% faster |
| busybox gzip | 5.50 | 5.39 | 2% faster |
| gcc, 8 files at -O2 | 17.31 | 17.27 | flat |
| pybench | 4.14 | 4.13 | flat |

**Why 7-Zip is slower: forwarding.** Its hottest block, 17% of what it runs,
is 130 alternating 32-bit `add` and `eor`: one dependency chain, which the
table stitches whole (entry 0).
- Paired, each `eor` takes the `add`'s result from a host register (fuse2's
  f2n/f2m).
- Stitched, every body reads its operands from cpu_state, so each link of the
  chain waits on a store and a load.

Three arms, 3 rounds, medians:

| | 7-Zip | pybench |
|---|---|---|
| pairs with forwarding (today's default) | 21.18 s | 4.17 s |
| pairs without forwarding (`fwd=0`) | 23.61 | 4.37 |
| stitched, no forwarding | 23.72 | 4.21 |

So on this core, taking out about 60% of the dispatches the pairs leave in
7-Zip bought nothing on its chain: stitched is no faster than paired without
forwarding. What pays there is
keeping results in host registers.

That made step 5 the next work, and the bit started off until it was done.

## Forwarding inside a stitched gadget (2026-12-04)

Step 5's first form, the pairs' own: each body may take one operand from the
body just before it, in the host register that body left its result in (x12
for what computes, x17 for what loads), as the second of a pair does (fuse2's
f2n/f2m). Which operand, if any, is the step's **choice**; a run's choices are
its **shape**. A body that does not forward is always correct.

- **jitprof** records the choice for every step after a block's first, for any
  two gadgets: the step token's ten-thousands digit, 1 the first operand, 2 the
  second (`jitprof_note_chain`, from gen.c's `arm64_chain_note`). It is
  `jit_pair_forwards`' test, made from each gadget's R_, K_ and OPS_ in pairs.h
  (gen-stitch.py writes them into stitch.h as `arm64_chain_info`).
- **jitprof-stitch.py** keys runs on (gadget, choice): `g+n`, `g+m` in
  stitch.tab for the steps after a run's first. `--no-shape` keys on the
  gadgets alone.
- **gen-stitch.py** builds a `+n` body with `fn` (`+m`: `fm`) set to the
  previous gadget's R_, as fuse2_one does. It refuses a choice the previous
  gadget's R_ or this one's K_ does not allow.
- **gen.c**: the trie's key is the gadget word with the choice in its low bits
  (a gadget is 4-aligned; `arm64_stitch_init` refuses the table otherwise). At
  each step the walk tries the step's own choice first
  (`arm64_chain_fw`, under the `fwd` bit), then the same gadget without one.

**What it costs in coverage: nothing to speak of.** The same 15-profile
analysis as §1 (`--frag`), keyed with and without shapes: every share moves by
0.7 points or less (7-Zip self 69.5 against 69.6 at K=1024; gcc loo 33.8
against 33.9). A sequence almost always runs with one shape.

**How much could forward.** Of the steps executed, the share whose operand is
the previous step's result: 7-Zip 35%, Python 20%, gzip 25%, the digests 18%,
sqlite3 16%, perl 17%, node 23%, openssl 3.5%. 7-Zip's
hottest block, the 130-instruction add/eor chain (17% of its run), is stitched
whole, and 126 of its bodies forward.

**Correctness.**
- stitch_run.c gained five value cases and two fault cases:
  - the same two gadgets forwarding into the first operand, the second, and
    neither (the table has all three, and the third must not forward);
  - a 32-bit result read as 64 bits and the reverse, and a store between,
    which leaves nothing to forward;
  - a load's result into an immediate, an extended and a shifted operand, and
    into a load's base;
  - into stores: the value and the base, a register offset's value from x12
    and from x17, a byte store, a pre-index pair's base;
  - mul and madd, the multiplies long and high, and mvn, which no pair
    forwards to;
  - the carry-in from a load, flags made from forwarded operands, a load into
    cbz;
  - faults in a body that took its base, or its value, from the one before.
  - Register 31 never reaches a body that forwards (the translator sends it to
    the generic gadgets), so there is no xzr case.
- **Controls:**
  - against a build without stitch-test.tab: all 34 cases "not stitched";
  - with every forwarded test body built to take the other operand: values
    wrong in six cases, then a segfault, a store's value used as its base;
  - with gen.c claiming a forward wherever the gadgets allow one: 18
    failures, the shape case's values among them;
  - with `stitch=0`: values only, and they pass.
- **The arm64 suite with the bit on** (1063 entries): Alpine 3.24.2 and
  Devuan, 397 PASS each, no failures (1.69 and 1.36 million stitched gadgets
  made).
- **Workload outputs identical with the bit off and on**, the same list as the
  prototype's (cmp.sh): 73,153 stitched gadgets made on Alpine, 41,583 on
  Devuan.

**Cost.** 714 KiB of code for 1063 entries (the prototype: 700 KiB for its
1024 profile entries).

**Timing: a win, so the bit is on.** Mac CLI, MBP5, build-o2,
alpine-arm64-test. `stitch=0` (the pairs, forwarding) and `stitch=1`
alternated in one binary, 4 rounds; medians:

| workload | stitch off | stitch on | |
|---|---|---|---|
| 7-Zip (`7z b 1 -mmt1 -md22`) | 21.06 s | 19.25 s | 8.6% faster |
| busybox digests | 2.49 | 2.23 | 10.3% faster |
| busybox gzip | 5.56 | 5.08 | 8.7% faster |
| pybench | 4.16 | 3.94 | 5.3% faster |
| gcc, 8 files at -O2 | 17.22 | 17.23 | flat |

7-Zip went from 9% slower to 8.6% faster. gcc is flat, likely because it has
the lowest coverage in §1 (37% self at K=1024 against a 61% ceiling): its time
is spread over more blocks than a 1024-entry table holds.

**On the M4 iPad (2026-12-05).** An Xcode build of beaee7a18
(Debug-ApplePleaseFixFB19282108, built on MBP5 and signed on the Air), M4 iPad
Pro, the Alpine3.24.2-aarch64 root through mount-root.sh. `stitch=0` and
`stitch=1` alternated in the one app (tests/bench-ab/benchf.sh, 6 rounds; the
digests 4 rounds with digest.sh, 48 MB each), battery 95% and charging,
thermal nominal throughout; medians:

| workload | stitch off | stitch on | |
|---|---|---|---|
| 7-Zip (`7z b 1 -mmt1 -md22`), MIPS | 1314 | 1423 | 8.3% faster |
| pybench fib, ms | 73.5 | 69.0 | 6.1% faster |
| pybench method | 318.5 | 314.0 | 1.4% faster |
| pybench dict | 860.5 | 830.0 | 3.5% faster |
| pybench str | 429.0 | 422.0 | 1.6% faster |
| md5sum, ms | 377.5 | 285.5 | 24.4% faster |
| sha1sum | 492.5 | 491.0 | flat |
| sha256sum | 1104.5 | 902.5 | 18.3% faster |
| sha512sum | 646.5 | 546.5 | 15.5% faster |
| cksum | 358.0 | 357.5 | flat |

The off and on ranges do not overlap for 7-Zip (1288-1331 against 1414-1431),
fib, md5, sha256 and sha512. The device agrees with the Mac on 7-Zip (8.3%
against 8.6%); the digests gain more on the device in the three that gain at
all.

`echo stitch=0 > /proc/ish/arm64_jit_fuse` turns it off; `fwd=0` turns off
forwarding in stitched gadgets as in pairs.

## The prototype, in order

1-3. **Generator, translator, contract: built** (see "The prototype as
   built"). Where it differs from what was planned here:
   - the generator writes `stitch.inc`, which control.S includes, not a
     `stitch.S` of its own (the bodies' macros live in control.S's
     assembly);
   - the translator matches the longest entry from the left. It does not cut
     maximal runs first;
   - the control made the test's runs from wrong bodies, rather than giving a
     load a fault path that names the wrong instruction. The generator can do
     the first alone, and it fails the fault cases too.
4. **Static parameter offsets.** Bodies read `[_ip, #offset]` at offsets known
   at assembly time, and `_ip` moves once per stitched gadget instead of once
   per body. The update of `_ip` is the one chain no core overlaps. With two updates a
   gadget, a guest `add` took 2.4 cycles on an M4 whatever it depended on
   (gadgets.h, `gret`). It is one a gadget since 559; this makes it one a run. A
   slow path sets `_ip` for the instruction it serves first, which is the
   `ahead` mechanism read_prep/write_prep already have. This needs a frag.h
   change, one family at a time, each measured.
5. **Forwarding across the run. First form built** (see "Forwarding inside a
   stitched gadget"): without it a stitched dependent chain was slower than
   paired. A pair
   hands its first result to the second in a register (fuse2). Across a run,
   which operand reads which earlier result is the run's dataflow **shape**.
   That is independent of the guest register numbers, so a key of (sequence,
   shape) still survives rebuilds.

   The first form is the pairs' own: each body may take one operand from the
   body just before it (f2n/f2m), chosen at translation time as
   `jit_pair_forwards` chooses it. A non-forwarding body is always correct, so
   a table entry without a shape is the fallback.
   - jitprof already records that choice (the `insns` field's thousands
     digit: 1 none, 2 the first operand, 3 the second), but only for the
     592 pairs pairs.h lists. It needs it for every two adjacent bodies, from
     each gadget's R_/OPS_ in pairs.h.
   - Then re-profile, key jitprof-stitch.py's runs on (gadget, choice), and
     count the shapes per sequence and what the table covers.
   - gen-stitch.py passes the choice to the body as fuse2_one does (`fn`/`fm`
     = the previous body's R_); gen.c's trie keys on (gadget word, choice).

   All three are done. The next form reaches further back: 7-Zip's second
   hottest block (3.7%) has 9 steps of which two can forward, because each
   operand comes from two or more bodies back. That needs a body to read a
   result older than the last one, which means more than two host registers
   kept live across the run, and the shape becomes which earlier body each
   operand reads.
6. **Timing.** The `stitch` bit off and on, alternated: done on the Mac CLI
   for the prototype and for step 5, and on the M4 iPad for step 5
   (2026-12-05). Then:
   - tests/bench-ab on the A10X, and on both iPads for each later lever (4,
     then deeper forwarding);
   - pybench, 7-Zip, the digests and a gcc compile.
7. **riscv64.** The same machinery: its frag.h, pairs.h and gen.c pass already
   mirror arm64's. i386 and amd64 have no frag.h bodies, so they are not in
   reach yet.

## Reproduce

On a Mac with the CLI built (`ninja -C build-o2 ish`) and the three roots:

```sh
bash tools/jitprof-stitch-workloads.sh            # ~5 min; profiles in ~/stitch/prof (~0.8 GB)
#   (A=, D=, P= name the roots when they are not in build/)
python3 tools/jitprof-stitch.py --frag --k 256,1024,4096 ~/stitch/prof/[ad]-*.prof
python3 tools/jitprof-stitch.py --frag --k 256,1024,4096 ~/stitch/prof/[ap]-*.prof
python3 tools/jitprof-key-survival.py ~/stitch/prof/a-py.prof ~/stitch/prof/p-py.prof
```

The 15-profile analysis takes about 7 minutes; the gcc profiles dominate.
`--sizes` takes `nm -n` of the same `ish` for the byte estimate.

The tables and the generated files. stitch-test.tab comes from a profile of the
test itself, compiled in a root (ISH_REAL_MNT mounts tests/manual at /realmnt):

```sh
python3 tools/jitprof-stitch.py --emit 1024 jit/guest-arm64/stitch.tab ~/stitch/prof/[adp]-*.prof
ISH_REAL_MNT=$PWD/tests/manual ./build-o2/ish -f build/alpine-arm64-test /bin/sh -c \
    "cc -O2 -I/realmnt -o /tmp/stitch_run /realmnt/arm64/stitch_run.c"
ISH_JIT_PROFILE=/tmp/t.prof ./build-o2/ish -f build/alpine-arm64-test /tmp/stitch_run --ranges
#   -> "stitch_run: cases LO HI" (its failures here are expected: the profile turns the pass off)
python3 tools/jitprof-stitch.py --test-runs LO HI jit/guest-arm64/stitch-test.tab /tmp/t.prof
python3 tools/gen-stitch.py jit/guest-arm64/pairs.h jit/guest-arm64/stitch.inc \
    jit/guest-arm64/stitch.h jit/guest-arm64/stitch.tab jit/guest-arm64/stitch-test.tab
```
