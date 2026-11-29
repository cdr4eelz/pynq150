#!/usr/bin/env python3
"""scene_check.py cmds|sums LOG - deterministic GPU line scene for comparing two bitstreams (14 vs 13).
cmds: gios commands: frame 1 shown, hwfill, proj7 sweeper sets at x=100/700/780, plus 64 fixed
pseudo-random lines (all octants, colours with and without a top byte), then an XOR checksum of
each row's 800 visible pixels (row stride 4 KB, base 0x10400000) via gios `copy SRC 0 C80`
(columns 800..1023 hold whatever DDR had and are skipped).
sums LOG: print the 600 row checksums found in a log (one per line), for diffing two runs."""
import random, re, sys
BASE = 0x10400000
def cmds():
    c = ["gs", "pf 1", "gf 1", "hwcolor 00102030", "hwfill", "@sleep 1"]
    k = 0
    for sx in (100, 700, 780):
        for x in range(sx - 12, sx + 13, 4):
            if 10 <= x < 790:
                c.append("hwcolor %08x" % [0x00ff8040, 0x8000ff00, 0x0040c0ff, 0xff123456][k % 4]); k += 1
                c += ["hwline 10 9 %d %d" % (x, y) for y in range(0, 600, 16)]
    r = random.Random(14)
    for i in range(64):
        c.append("hwcolor %08x" % (r.getrandbits(32) & (0x00ffffff if i % 3 == 0 else 0xffffffff)))
        c.append("hwline %d %d %d %d" % (r.randrange(800), r.randrange(600), r.randrange(800), r.randrange(600)))
    c += ["@sleep 2", "gs"]
    c += ["copy %08x 0 c80" % (BASE + y * 4096) for y in range(600)]
    return c
if sys.argv[1] == "cmds":
    print("\n".join(cmds()))
else:
    t = open(sys.argv[2], errors="replace").read()
    for m in re.finditer(r"> copy ([0-9a-f]{8}) 0 [0-9a-f]+\s*\n([0-9a-f]{8})", t):
        print(m.group(1), m.group(2))
