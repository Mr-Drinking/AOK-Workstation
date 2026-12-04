# Gadget stitching: a hot run of gadgets as one gadget

Started 2026-12-04. Status: **measured, go**; nothing built in the engine yet.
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

## The prototype, in order

1. **Generator.** `tools/gen-stitch.py TABLE` writes:
   - `jit/guest-arm64/stitch.S`: one gadget per table entry, its bodies from
     frag.h with `last` 0, the last with `last` 1, the stubs after;
   - `jit/guest-arm64/stitch.h`: the table, as sequences of gadget symbols.

   The table itself, `jit/guest-arm64/stitch.tab`, comes from
   `jitprof-stitch.py` (to add: `--emit K`), regenerated like pairs.h. Its
   build-time and binary-size costs are measured at K = 1024 and K = 4096.
2. **Translator.** At the block's end, before the pair pass: for each maximal
   run, take its sequence, or with pieces the longest entries from the left.
   - Replace the first gadget word with the stitched gadget's, and take out the
     other gadget words between the parameters, as `jit_pair_fuse` does, moving
     `jump_ip` with them.
   - What the table does not cover gets the pairs as today. That needs the
     steps' positions recorded per block, which `jit_pair_fuse` keeps only one
     at a time.
   - `single_step` turns it off, as for pairs.
   - A `stitch` bit in `/proc/ish/arm64_jit_fuse` gives the A/B.
3. **Contract.** Each body reads its own parameters and commits its result
   before the next starts, so a fault or signal in body k finds bodies 1..k-1
   done, as between gadgets. That is the pairs' contract, already proved by
   tests/manual/arm64/pair_fusion.c.

   `tests/manual/arm64/stitch_run.c` checks:
   - values through runs of each family;
   - a fault in the first, a middle and the last body (registers and the
     reported address);
   - a branch as the last body;
   - with its control: a stitched load's fault path made to name the wrong
     instruction fails it.

   Then the arm64 suite with the bit on.
4. **Static parameter offsets.** Bodies read `[_ip, #offset]` at offsets known
   at assembly time, and `_ip` moves once per stitched gadget instead of once
   per body. The update of `_ip` is the one chain no core overlaps. With two updates a
   gadget, a guest `add` took 2.4 cycles on an M4 whatever it depended on
   (gadgets.h, `gret`). It is one a gadget since 559; this makes it one a run. A
   slow path sets `_ip` for the instruction it serves first, which is the
   `ahead` mechanism read_prep/write_prep already have. This needs a frag.h
   change, one family at a time, each measured.
5. **Forwarding across the run.** A pair hands its first result to the second
   in a register (fuse2). Across a run, which operand reads which earlier
   result is the run's dataflow **shape**. That is independent of the guest
   register numbers, so a key of (sequence, shape) still survives rebuilds.

   Measure first, because shapes split the table: jitprof has to record a
   step's parameter words (today it records only the gadget). Then count the
   shapes per sequence and what a (sequence, shape) table covers.
6. **Timing.** The `stitch` bit off and on, alternated. Then:
   - tests/bench-ab on the M4 and the A10X, one build per lever (1–3, then 4,
     then 5);
   - pybench, 7-Zip, the digests and a gcc compile.
7. **riscv64.** The same machinery: its frag.h, pairs.h and gen.c pass already
   mirror arm64's. i386 and amd64 have no frag.h bodies, so they are not in
   reach yet.

## Reproduce

On a Mac with the CLI built (`ninja -C build-o2 ish`) and the three roots:

```sh
bash tools/jitprof-stitch-workloads.sh            # ~5 min; profiles in ~/stitch/prof (~0.8 GB)
python3 tools/jitprof-stitch.py --frag --k 256,1024,4096 ~/stitch/prof/[ad]-*.prof
python3 tools/jitprof-stitch.py --frag --k 256,1024,4096 ~/stitch/prof/[ap]-*.prof
python3 tools/jitprof-key-survival.py ~/stitch/prof/a-py.prof ~/stitch/prof/p-py.prof
```

The 15-profile analysis takes about 7 minutes; the gcc profiles dominate.
`--sizes` takes `nm -n` of the same `ish` for the byte estimate.
