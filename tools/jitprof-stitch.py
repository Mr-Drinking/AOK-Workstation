#!/usr/bin/env python3
"""jitprof-stitch.py [options] PROFILE... -- would stitched gadgets pay, and would
a table of them chosen from some programs serve others?

A stitched gadget is the fused pairs (jit/guest-arm64/frag.h, pairs.h) taken
from two bodies to N: the bodies of a run of gadgets one after another, then
one dispatch. This reads the "arm64g"/"riscv64g" lines of ISH_JIT_PROFILE files
(jit/jitprof.c: each block as the gadgets it was translated to, before pairing,
with the pair pass's marks) and asks, per profile:

  - how many dispatches the block's gadgets would take with no fusion (none),
    and with the pair pass as it ran (pairs, from the marks);
  - a RUN is a maximal stretch of steps whose gadgets all have a body in
    frag.h (an F_ line in pairs.h), where a gadget that ends a block (an F_
    with no NP_) may only come last. A run of L steps stitched is one
    dispatch. Steps with no body stay as they are;
  - ceiling: every run of two or more stitched;
  - a TABLE is the K runs (as gadget-name sequences) that save the most
    dispatches beyond the pairs, by their mean share across the training
    profiles. A run is stitched when its sequence is in the table (exact),
    or -- with --frag -- when table entries cover pieces of it, longest first
    from the left; what is left keeps its pairs.
  - self: the table trained on every profile given, this one included (what
    a table made from the very programs it serves gets, like AOJIT's);
    loo: trained on every profile but this one; cross: trained only on the
    profiles of the other group (--groups: a profile's group is the part of
    its file name before the first '-', e.g. a-gcc / d-gcc).

Every share is of the dispatches with no fusion. Options:
  --pairs PAIRS_H   default jit/guest-arm64/pairs.h
  --k K[,K...]      table sizes, default 256,1024,4096
  --frag            also match table entries as pieces of longer runs
  --sizes NM_FILE   `nm -n ish` output: estimate a table's bytes from the
                    gadgets' symbol spacing (a body = its gadget less a
                    20-byte dispatch)
  --top N           list the N most valuable sequences of the full table
  --emit K FILE     instead of the report: write the K-entry table trained on
                    every profile given, one sequence a line, most valuable
                    first -- jit/guest-arm64/stitch.tab, for tools/gen-stitch.py
  --no-shape        key runs on the gadgets alone. By default a step after a
                    run's first is "g+n" or "g+m" when it could take its first
                    or second operand from the step before it (the profile's
                    ten-thousands digit, jit/gen.c's arm64_chain_fw): a stitched
                    body that forwards, as the second of a pair does
  --test-runs LO HI FILE
                    instead of the report: write the runs of the blocks that
                    start at LO..HI (stitch_run --ranges prints them) that follow
                    a `csel ..., eq`, tests/manual/arm64/stitch_run.c's separator --
                    jit/guest-arm64/stitch-test.tab
"""
import sys, re, collections, os

args = sys.argv[1:]
pairs_h = 'jit/guest-arm64/pairs.h'
ks = [256, 1024, 4096]
frag = False
nm_file = None
top = 0
emit = None
shape = True
test_runs = None
paths = []
while args:
    a = args.pop(0)
    if a == '--pairs': pairs_h = args.pop(0)
    elif a == '--k': ks = [int(x) for x in args.pop(0).split(',')]
    elif a == '--frag': frag = True
    elif a == '--sizes': nm_file = args.pop(0)
    elif a == '--top': top = int(args.pop(0))
    elif a == '--emit': emit = (int(args.pop(0)), args.pop(0))
    elif a == '--no-shape': shape = False
    elif a == '--test-runs': test_runs = (int(args.pop(0), 16), int(args.pop(0), 16), args.pop(0))
    elif a.startswith('--'): sys.exit('unknown option ' + a)
    else: paths.append(a)
if not paths:
    sys.exit(__doc__)

src = open(pairs_h).read()
bodies = set(re.findall(r'^#define F_(\w+) ', src, re.M))
middles = set(re.findall(r'^#define NP_(\w+) ', src, re.M))
enders = bodies - middles
prefix = 'riscv64_' if 'riscv64' in pairs_h else 'arm64_'

def strip(name):
    # jitprof prints the symbol less its leading underscore: gadget_arm64_x.
    for p in ('gadget_' + prefix, 'gadget_'):
        if name.startswith(p):
            return name[len(p):]
    return name

# profile -> list of (count, [(gadget, fused_onto_previous, forward)])
profiles = []
for path in paths:
    blocks = []
    for line in open(path):
        p = line.split()
        if len(p) < 4 or p[0] not in ('arm64g', 'riscv64g'):
            continue
        n = int(p[1])
        if n == 0:
            continue
        steps = []
        for t in p[3:]:
            name, w, c = t.rsplit('/', 2)
            c = int(c)
            steps.append((strip(name), (c // 100) % 10 != 0, (c // 10000) % 10 if shape else 0))
        blocks.append((n, steps))
    tag = os.path.basename(path)
    if tag.endswith('.prof'):
        tag = tag[:-5]
    profiles.append((tag, blocks))

def key_of(steps, a, b):
    """A run's table key: its gadgets, each after the first marked with the
    operand it could take from the one before it."""
    return tuple(steps[k][0] + ('+n', '+m')[steps[k][2] - 1] if k > a and steps[k][2] in (1, 2)
                 else steps[k][0] for k in range(a, b))

def plain(tok):
    return tok.partition('+')[0]

def runs_of(steps):
    """Split a block's steps into maximal runs: [(start, end)] half-open, each
    of gadgets with bodies, an ender only last."""
    out = []
    i = 0
    n = len(steps)
    while i < n:
        g = steps[i][0]
        if g not in middles:
            if g in enders and i + 1 == n:
                pass  # a lone ender: a run of one, nothing to stitch
            i += 1
            continue
        j = i
        while j < n and steps[j][0] in middles:
            j += 1
        if j < n and steps[j][0] in enders:
            j += 1
        out.append((i, j))
        i = j
    return out

if test_runs is not None:
    lo, hi, out = test_runs
    found = []
    for path in paths:
        for line in open(path):
            p = line.split()
            if len(p) < 4 or p[0] != 'arm64g' or not lo <= int(p[2], 16) < hi:
                continue
            steps = []
            for t in p[3:]:
                name, w, c = t.rsplit('/', 2)
                steps.append((strip(name), False, (int(c) // 10000) % 10 if shape else 0))
            for i, j in runs_of(steps):
                key = key_of(steps, i, j)
                # csel's step is its condition's gadget, then csel's
                if j - i >= 2 and i > 0 and steps[i - 1][0] in ('cond_eq', 'csel') and key not in found:
                    found.append(key)
    if not found:
        sys.exit('no runs after a csel in blocks at %#x..%#x' % (lo, hi))
    with open(out, 'w') as f:
        f.write('# The runs tests/manual/arm64/stitch_run.c stitches, so that it tests stitched\n')
        f.write('# gadgets whatever the profiles chose: %d, from a profile of the test.\n' % len(found))
        f.write('# Written by tools/jitprof-stitch.py --test-runs; tools/gen-stitch.py builds from it.\n')
        for key in found:
            f.write(' '.join(key) + '\n')
    print('%d runs, %d gadgets' % (len(found), sum(len(k) for k in found)))
    sys.exit(0)

def pair_dispatches(steps, a, b):
    """Dispatches the pair pass left in steps[a:b]."""
    return sum(1 for k in range(a, b) if not (k > a and steps[k][1]))

# Per profile: totals, and each run sequence's saving beyond the pairs.
stats = {}
for tag, blocks in profiles:
    none = pairs = 0
    ceil_saved = 0
    savings = collections.Counter()
    runs = []  # (count, key, steps, a, b) for re-scoring against tables
    for n, steps in blocks:
        none += n * len(steps)
        pairs += n * sum(1 for (g, f, _) in steps if not f)
        for a, b in runs_of(steps):
            if b - a < 2:
                continue
            key = key_of(steps, a, b)
            pd = pair_dispatches(steps, a, b)
            s = n * (pd - 1)
            ceil_saved += s
            if s:
                savings[key] += s
            runs.append((n, key, steps, a, b, pd))
    stats[tag] = dict(none=max(none, 1), pairs=pairs, ceil=pairs - ceil_saved,
                      savings=savings, runs=runs)

def table(train, k):
    score = collections.Counter()
    for t in train:
        st = stats[t]
        for key, s in st['savings'].items():
            score[key] += s / st['none']
    return [key for key, _ in score.most_common(k)]

def frag_cover(key, tab_by_first, maxlen):
    """Dispatches for a run whose whole sequence is not in the table: table
    entries matched as pieces, longest first, left to right. Returns
    (dispatches, matched_positions) -- the unmatched steps keep their pairs,
    which the caller counts."""
    pieces = []
    i = 0
    L = len(key)
    while i < L:
        best = 0
        # a piece's first body has none before it to forward from
        first = plain(key[i])
        for cand in tab_by_first.get(first, ()):
            l = len(cand)
            if l > best and l <= L - i and (first,) + key[i + 1:i + l] == cand:
                best = l
        if best >= 2:
            pieces.append((i, i + best))
            i += best
        else:
            i += 1
    return pieces

def run_dispatches(steps, a, b, pieces):
    """Dispatches in steps[a:b] when `pieces` (run-relative, half-open) are
    stitched: one each; a step outside them still rides on the one before it
    only if that pair is intact, i.e. the one before is outside them too."""
    inside = [False] * (b - a)
    for i, j in pieces:
        for k in range(i, j):
            inside[k] = True
    d = len(pieces)
    for k in range(b - a):
        if inside[k]:
            continue
        fused = steps[a + k][1] and k > 0 and not inside[k - 1]
        if not fused:
            d += 1
    return d

def score(tag, tab):
    st = stats[tag]
    tset = set(tab)
    by_first = collections.defaultdict(list)
    if frag:
        for key in tab:
            by_first[key[0]].append(key)
    d = st['pairs']
    for n, key, steps, a, b, pd in st['runs']:
        if key in tset:
            d -= n * (pd - 1)
        elif frag:
            pieces = frag_cover(key, by_first, 0)
            if pieces:
                d -= n * (pd - run_dispatches(steps, a, b, pieces))
    return d

tags = [t for t, _ in profiles]
if emit is not None:
    k, out = emit
    with open(out, 'w') as f:
        f.write('# Stitched gadgets for the arm64 guest: the %d runs of gadgets that save the\n' % k)
        f.write('# most dispatches beyond the fused pairs, by mean share across %d profiles\n' % len(tags))
        f.write('# (%s). One a line, most valuable first.\n' % ' '.join(tags))
        f.write('# Written by tools/jitprof-stitch.py --emit; tools/gen-stitch.py builds from it.\n')
        for key in table(tags, k):
            f.write(' '.join(key) + '\n')
    sys.exit(0)
groups = {t: t.split('-', 1)[0] for t in tags}
pct = lambda tag, d: 100.0 * (1 - d / stats[tag]['none'])

sizes = {}
if nm_file:
    syms = []
    for line in open(nm_file):
        p = line.split()
        if len(p) >= 3 and p[1] in ('T', 't'):
            syms.append((int(p[0], 16), p[2]))
    syms.sort()
    for (addr, name), (nxt, _) in zip(syms, syms[1:]):
        name = name.lstrip('_')
        if name.startswith('gadget_' + prefix):
            sizes[name[len('gadget_' + prefix):]] = nxt - addr

def table_bytes(tab):
    if not sizes:
        return None
    total = 0
    for key in tab:
        total += sum(max(sizes.get(g, 64) - 20, 4) for g in key) + 20
    return total

print('Shares are of the dispatches with no fusion. %d profiles; %d gadgets with bodies, %d of them only last.%s' % (
    len(tags), len(bodies), len(enders), ' Tables also match as pieces (--frag).' if frag else ''))
print()
hdr = '%-8s %6s %6s %6s' % ('profile', 'pairs', 'ceil', 'runlen')
for k in ks:
    hdr += ' | K=%-5d self   loo  cross' % k
print(hdr)
full = {k: table(tags, k) for k in ks}
for tag in tags:
    st = stats[tag]
    # mean run length, weighted by executions
    tot = sum(n * (b - a) for n, key, steps, a, b, pd in st['runs'])
    cnt = sum(n for n, key, steps, a, b, pd in st['runs'])
    line = '%-8s %5.1f%% %5.1f%% %6.1f' % (tag, pct(tag, st['pairs']), pct(tag, st['ceil']), tot / max(cnt, 1))
    others = [t for t in tags if t != tag]
    cross_train = [t for t in tags if groups[t] != groups[tag]]
    for k in ks:
        s = pct(tag, score(tag, full[k]))
        l = pct(tag, score(tag, table(others, k)))
        c = pct(tag, score(tag, table(cross_train, k))) if cross_train else float('nan')
        line += ' |        %5.1f %5.1f %5.1f' % (s, l, c)
    print(line)
print()
for k in ks:
    b = table_bytes(full[k])
    lens = [len(key) for key in full[k]]
    print('K=%d: entries %d, mean length %.1f, longest %d%s' % (
        k, len(lens), sum(lens) / max(len(lens), 1), max(lens or [0]),
        ', about %.0f KiB of code' % (b / 1024) if b is not None else ''))
if top:
    print()
    sc = collections.Counter()
    for t in tags:
        for key, s in stats[t]['savings'].items():
            sc[key] += s / stats[t]['none']
    for key, v in sc.most_common(top):
        print('%6.2f%%  %s' % (100.0 * v / len(tags), ' '.join(key)))
