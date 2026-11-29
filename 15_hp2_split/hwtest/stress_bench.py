#!/usr/bin/env python3
"""stress_bench.py - run cs150-1245/software/stress (X5 dmem app) at several load levels and
collect its per-second lines plus the PL perf counters (PYNQ Pmod UART only).

  stress_bench.py --hex STRESS.hex --levels 0,3,6,9 [--cpu 0|1] [--secs 15] [--capture-dir D]
                  [--tag T] [--log F] [--json F]
For each level: (first time: gios `file 50000000 N` load), sw 7 800000c0, jal 50000000, key
'<L>' (+ 'c' for CPU traffic; the app clears the counters itself on every key), wait 3 s, press
the key again (fresh counter window), collect --secs of 'S ...' lines, optional HDMI capture,
'q' (HALT -> counters freeze), back at the gios prompt read every counter.
"""
import argparse, json, os, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from perf_bench import Gios, PYNQ, derived, show

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hex", required=True)
    ap.add_argument("--levels", default="0,3,6,9")
    ap.add_argument("--cpu", type=int, default=0)
    ap.add_argument("--secs", type=float, default=15)
    ap.add_argument("--capture-dir"); ap.add_argument("--tag", default="run")
    ap.add_argument("--port", default=PYNQ); ap.add_argument("--log"); ap.add_argument("--json")
    a = ap.parse_args()
    g = Gios(a.port, a.log)
    g.out("\n#### %s stress_bench %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S %Z"), " ".join(sys.argv[1:])))
    if not g.sync(): sys.exit("no gios prompt")
    words = [l.strip() for l in open(a.hex) if l.strip() and not l.startswith("@")]
    def loaded():
        ok = True
        for i in (0, len(words) // 2, len(words) - 1):
            m = re.search(r"%08x:([0-9a-f]{8})" % (0x50000000 + 4 * i), g.cmd("lw %08x" % (0x50000000 + 4 * i)))
            ok = ok and bool(m) and m.group(1) == words[i]
        return ok
    if not loaded():
        g.out("\n#### loading %d words into X5\n" % len(words))
        g.typ("file 50000000 %d " % (4 * len(words)))
        for w in words: g.typ(w)
        g.drain(10, "> ")
        if not loaded(): sys.exit("X5 load verify failed")
    res = {"tag": a.tag, "time": time.strftime("%Y-%m-%d %H:%M:%S %Z"), "cpu": a.cpu, "runs": []}
    for L in [int(x) for x in a.levels.split(",")]:
        g.cmd("sw 7 800000c0")
        g.typ("jal 50000000\r"); g.drain(1.0)
        if a.cpu: g.typ("c"); g.drain(0.3)
        g.typ(str(L)); g.drain(3.0)
        g.typ(str(L))                                   # restart the counter window
        buf, t0, cap = "", time.time(), None
        while time.time() - t0 < a.secs:
            b, _ = g.drain(0.5); buf += b
            if a.capture_dir and cap is None and time.time() - t0 > a.secs / 2:
                cap = os.path.join(a.capture_dir, "%s_L%d_c%d.png" % (a.tag, L, a.cpu))
                r = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "capture_frame.sh"), cap, "200"],
                                   capture_output=True, text=True)
                g.out("\n#### capture %s rc=%d %s\n" % (cap, r.returncode, (r.stdout + r.stderr).strip()[-200:]))
        g.typ("q")
        b, ok = g.drain(10.0, "> "); buf += b
        if not ok: g.sync()
        S = [dict((k, int(v)) for k, v in re.findall(r"(\w+)=(\d+)", m))
             for m in re.findall(r"^S (.*)$", buf, re.M)]
        v = g.read_counters(); show(g, "%s stress L=%d cpu=%d %ss" % (a.tag, L, a.cpu, a.secs), v)
        res["runs"].append({"level": L, "S": S, "v": v, "d": derived(v), "capture": cap, "uart_tail": buf[-800:]})
        if a.json: json.dump(res, open(a.json, "w"), indent=1)
    g.cmd("sw 6 800000c0")

if __name__ == "__main__":
    main()
