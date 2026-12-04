#!/usr/bin/env python3
# jitprof-key-survival.py OLD.prof NEW.prof -- of NEW's executed guest
# instructions, the share in blocks whose key also occurs among OLD's blocks:
# keyed on the guest instruction words (what an ahead-of-time cache of
# translated guest code has to match), and keyed on the gadget sequence (what a
# table of stitched gadgets has to match). OLD and NEW: ISH_JIT_PROFILE files of
# two builds of the same program (docs/gadget_stitching_plan.md). arm64 only.
import sys

def load(path):
    blocks = []  # (count, words, gadgets)
    words = None
    for line in open(path):
        p = line.split()
        if len(p) < 3:
            continue
        if p[0] == 'arm64':
            words = (int(p[1]), tuple(p[3:]))
        elif p[0] == 'arm64g' and words is not None:
            n = int(p[1])
            gad = tuple(t.rsplit('/', 2)[0] for t in p[3:])
            if n and words[0] == n:
                blocks.append((n, words[1], gad))
            words = None
    return blocks

old, new = load(sys.argv[1]), load(sys.argv[2])
ow = {w for _, w, _ in old}
og = {g for _, _, g in old}
tot = sum(n * len(w) for n, w, _ in new)
bw = sum(n * len(w) for n, w, _ in new if w in ow)
bg = sum(n * len(w) for n, w, g in new if g in og)
print('%-28s  bytes %5.1f%%   gadgets %5.1f%%   (%d blocks ran)' % (
    sys.argv[2].split('/')[-1] + ' from ' + sys.argv[1].split('/')[-1], 100.0 * bw / tot, 100.0 * bg / tot, len(new)))
