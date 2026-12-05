#!/usr/bin/env python3
"""jitprof-libc.py [--split DIR] [--rest DIR] LIB... -- PROFILE... -- which of
an arm64 ISH_JIT_PROFILE's blocks are a library's code, and how much they run.

The question behind it (docs/gadget_stitching_plan.md, "The C library"): the
routines of the C library are run by every program, so a stitch table's runs
from them could serve programs the table never saw.

A profile's "arm64" lines give each block's guest address and its instruction
words (jit/jitprof.c). A LIB is an ELF shared object from a root (musl's
ld-musl-aarch64.so.1; glibc's libc.so.6, ld-linux-aarch64.so.1, libm.so.6).
A block is the library's when its words are the library's bytes at the place
the block's address falls in the library as loaded:
  - where it is loaded, per process: every block of four words or more whose
    first four words occur in the library's executable segments votes for the
    page-aligned base that would put them there; a base with two votes, or one
    from a block of eight words or more, is taken;
  - then a block is the library's when, at some base taken, its address lands
    in an executable segment and all its words match the bytes there.
A short block common to every program (a lone `ret`) is not counted unless it
is at its place in the library.

Prints, per profile, the share of the dispatches with no fusion (each step one)
that each library's blocks take, and the bases found. --split DIR writes
DIR/<tag>.prof with only the libraries' blocks (both their lines), --rest DIR
the others: profiles for jitprof-stitch.py and jitprof-key-survival.py.

As a module (jitprof-stitch.py --libc): libc_lines(path, libs) is the set of
the line numbers (from 0) of the "arm64g" lines of the libraries' blocks.
"""
import collections, os, struct, sys

def load_lib(path):
    """(name, data, executable segments as (vaddr, offset, size), index of
    each 16-byte chunk at a 4-aligned place to its vaddrs)."""
    data = open(path, 'rb').read()
    if data[:4] != b'\x7fELF' or data[4] != 2 or data[5] != 1:
        sys.exit('%s: not a 64-bit little-endian ELF file' % path)
    phoff, = struct.unpack_from('<Q', data, 32)
    phentsize, phnum = struct.unpack_from('<HH', data, 54)
    segs = []
    for i in range(phnum):
        p_type, p_flags, p_offset, p_vaddr, _, p_filesz = struct.unpack_from('<IIQQQQ', data, phoff + i * phentsize)
        if p_type == 1 and p_flags & 1:  # PT_LOAD, PF_X
            segs.append((p_vaddr, p_offset, p_filesz))
    index = collections.defaultdict(list)
    for vaddr, off, size in segs:
        for k in range(0, size - 15, 4):
            index[data[off + k:off + k + 16]].append(vaddr + k)
    return (os.path.basename(path), data, segs, index)

def _blocks(path):
    """(line number of the arm64g line, address, words as bytes) per block."""
    out = []
    words = None
    with open(path) as f:
        for ln, line in enumerate(f):
            if line.startswith('arm64 '):
                p = line.split()
                words = (int(p[2], 16), b''.join(struct.pack('<I', int(w, 16)) for w in p[3:]))
            elif line.startswith('arm64g '):
                p = line.split()
                if words is not None and words[0] == int(p[2], 16):
                    out.append((ln, words[0], words[1]))
                words = None
    return out

def _at(lib, base, addr, code):
    _, data, segs, _ = lib
    v = addr - base
    for vaddr, off, size in segs:
        if vaddr <= v and v + len(code) <= vaddr + size:
            o = off + v - vaddr
            return data[o:o + len(code)] == code
    return False

def classify(path, libs):
    """{arm64g line number: library name}, and {library name: [bases]}."""
    blocks = _blocks(path)
    found = {}
    bases = {}
    for lib in libs:
        name, _, _, index = lib
        votes = collections.Counter()
        strong = set()
        for ln, addr, code in blocks:
            if len(code) < 16:
                continue
            for v in index.get(code[:16], ()):
                base = addr - v
                if base & 0xfff == 0 and _at(lib, base, addr, code):
                    votes[base] += 1
                    if len(code) >= 32:
                        strong.add(base)
        taken = sorted(b for b, c in votes.items() if c >= 2 or b in strong)
        bases[name] = taken
        for ln, addr, code in blocks:
            if ln not in found and any(_at(lib, b, addr, code) for b in taken):
                found[ln] = name
    return found, bases

_cache = {}
def libc_lines(path, lib_paths):
    libs = []
    for p in lib_paths:
        if p not in _cache:
            _cache[p] = load_lib(p)
        libs.append(_cache[p])
    return set(classify(path, libs)[0])

def main():
    args = sys.argv[1:]
    split = rest = None
    while args and args[0].startswith('--') and args[0] != '--':
        a = args.pop(0)
        if a == '--split': split = args.pop(0)
        elif a == '--rest': rest = args.pop(0)
        else: sys.exit('unknown option ' + a)
    if '--' not in args:
        sys.exit(__doc__)
    i = args.index('--')
    libs = [load_lib(p) for p in args[:i]]
    paths = args[i + 1:]
    names = [l[0] for l in libs]
    print('%-14s %8s  %s' % ('profile', 'all', '  '.join('%8s' % n[:8] for n in names)))
    for path in paths:
        tag = os.path.basename(path)
        if tag.endswith('.prof'):
            tag = tag[:-5]
        found, bases = classify(path, libs)
        tot = 0
        by = collections.Counter()
        keep = {}
        with open(path) as f:
            lines = f.readlines()
        for ln, line in enumerate(lines):
            if line.startswith('arm64g '):
                p = line.split()
                d = int(p[1]) * (len(p) - 3)
                tot += d
                if ln in found:
                    by[found[ln]] += d
        print('%-14s %7.1f%%  %s   bases %s' % (tag, 100.0 * sum(by.values()) / max(tot, 1),
              '  '.join('%7.1f%%' % (100.0 * by[n] / max(tot, 1)) for n in names),
              ' '.join('%s:%d' % (n.split('.')[0], len(bases[n])) for n in names)))
        for d, want in ((split, True), (rest, False)):
            if d is None:
                continue
            os.makedirs(d, exist_ok=True)
            with open(os.path.join(d, tag + '.prof'), 'w') as f:
                for ln, line in enumerate(lines):
                    if line.startswith('arm64g '):
                        if (ln in found) == want:
                            if ln > 0 and lines[ln - 1].startswith('arm64 '):
                                f.write(lines[ln - 1])
                            f.write(line)
                    elif not line.startswith('arm64 '):
                        f.write(line)

if __name__ == '__main__':
    main()
