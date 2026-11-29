#!/usr/bin/env python3
"""perf_bench.py - 14_line_runs board measurements over the gios UART (PYNQ Pmod UART only).

  perf_bench.py lines  [--x 100,300,500,700,780] [--log F] [--json F]
      Synthetic proj7 sweeper: for each sweep position X, clear the perf counters, draw
      exactly proj7's sweeper lines with gios hwline (7 columns X-12..X+12 step 4, rows
      0..592 step 16, each a line from (10,9) to (x,y), white) into frame 2 while frame 1
      is displayed, freeze, and read every counter. GPU_BUSY is the GPU's own draw time,
      so the UART pacing between hwline commands does not count.
  perf_bench.py proj7  --sweeper on|off [--secs N] [--capture PNG] [--log F] [--json F]
      Clear counters (freeze-on-halt armed), jal 60000000 (proj7 in X6), 'z' toggles the
      sweeper, run N s collecting proj7's per-second FPS lines, optional HDMI capture,
      'q' (proj7 HALT writes HALT_VAL -> counters freeze), back at gios read every counter.
  perf_bench.py read   read and print all counters now.
"""
import argparse, json, os, re, subprocess, sys, time
import serial

PYNQ = "/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AV0KR19T-if00-port0"   # ttyUSB2 (since the 15:17 replug)
XUPV5 = ("FTELAF9K", "ttyUSB3")                                        # never open
NAMES = ["CYC", "GPU_BUSY", "GPU_WREQ", "GPU_WR", "GPU_ST_PIXF", "GPU_ST_CPU", "GPU_ST_GATE",
         "GPU_RD", "PIXF_RD", "CPU_RD", "CPU_WR", "RC_BACKLOG", "RC_FFULL", "AXI_WR", "AXI_RD",
         "WR_OS_SUM", "RD_OS_SUM", "WR_OS_MAX", "RD_OS_MAX", "FRAMES", "FRAME_LAST", "FRAME_MAX",
         "VSYNC", "MISSED", "GBUSY_LAST", "GBUSY_MAX", "WR_OS_SUM_HI", "RD_OS_SUM_HI",
         "PF_OS_SUM", "PF_OS_MAX", "UF_EVENTS", "ID"]

class Gios:
    def __init__(s, port, log, cdelay=0.004):
        if any(x in port or x in os.path.realpath(port) for x in XUPV5):
            sys.exit("refusing: that is the XUPV5 UART")
        s.ser = serial.Serial(port, 115200, timeout=0.05)
        s.log = open(log, "a") if log else None
        s.cd = cdelay
    def out(s, t):
        sys.stdout.write(t); sys.stdout.flush()
        if s.log: s.log.write(t); s.log.flush()
    def drain(s, secs, until=None):
        buf, t_end = "", time.time() + secs
        while time.time() < t_end:
            d = s.ser.read(4096).decode("latin-1")
            if d:
                s.out(d); buf += d
                if until and buf.endswith(until): return buf, True
        return buf, False
    def typ(s, t):
        for ch in t:
            s.ser.write(ch.encode("latin-1")); time.sleep(s.cd)
    def cmd(s, c, timeout=8.0):
        s.typ(c + "\r")
        buf, ok = s.drain(timeout, "> ")
        if not ok: s.out("\n#### TIMEOUT on '%s'\n" % c)
        return buf
    def sync(s):
        s.typ("\r"); return s.drain(1.5, "> ")[1]
    def read_counters(s):
        v = {}
        for i, n in enumerate(NAMES):
            s.cmd("sw %x 800000c4" % i)
            m = re.search(r"800000c8:([0-9a-f]{8})", s.cmd("lw 800000c8"))
            v[n] = int(m.group(1), 16) if m else None
        return v

def derived(v):
    d = {}
    c = lambda k: v.get(k) or 0
    if c("GPU_WR"): d["gpu_busy_clk_per_wr"] = c("GPU_BUSY") / c("GPU_WR")
    if c("GPU_WREQ"):
        for k in ("GPU_ST_PIXF", "GPU_ST_CPU", "GPU_ST_GATE"):
            d[k.lower() + "_frac_of_wreq"] = c(k) / c("GPU_WREQ")
    if c("GPU_BUSY"): d["wreq_frac_of_busy"] = c("GPU_WREQ") / c("GPU_BUSY")
    wsum = c("WR_OS_SUM") + (c("WR_OS_SUM_HI") << 32)
    rsum = c("RD_OS_SUM") + (c("RD_OS_SUM_HI") << 32)
    if c("AXI_WR"): d["wr_lat_clk"] = wsum / c("AXI_WR")
    if c("AXI_RD"): d["rd_lat_clk"] = rsum / c("AXI_RD")
    if c("CYC"):
        d["wr_MBps"] = c("AXI_WR") * 32 / (c("CYC") / 50e6) / 1e6
        d["rd_MBps"] = c("AXI_RD") * 32 / (c("CYC") / 50e6) / 1e6
        d["backlog_frac"] = c("RC_BACKLOG") / c("CYC")
    if c("GPU_BUSY"):
        d["gpu_wr_MBps_while_busy"] = c("GPU_WR") * 32 / (c("GPU_BUSY") / 50e6) / 1e6
        d["gpu_px_per_us_while_busy"] = c("GPU_WR") / (c("GPU_BUSY") / 50.0)
    for k in ("FRAME_LAST", "FRAME_MAX", "GBUSY_LAST", "GBUSY_MAX"):
        if c(k): d[k.lower() + "_ms"] = c(k) / 50e3
    return d

def show(g, tag, v):
    g.out("\n#### COUNTERS %s\n" % tag)
    for n in NAMES: g.out("  %-12s %12s\n" % (n, v[n]))
    for k, x in derived(v).items(): g.out("  %-28s %10.3f\n" % (k, x))

def sweeper_lines(x0):
    L = []
    for x in range(x0 - 12, x0 + 13, 4):
        if 10 <= x < 790:
            for y in range(0, 600, 16): L.append((x, y))
    return L

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["lines", "proj7", "read"])
    ap.add_argument("--port", default=PYNQ)
    ap.add_argument("--log"); ap.add_argument("--json")
    ap.add_argument("--x", default="100,300,500,700,780")
    ap.add_argument("--sweeper", choices=["on", "off"], default="off")
    ap.add_argument("--secs", type=float, default=20)
    ap.add_argument("--capture")
    a = ap.parse_args()
    g = Gios(a.port, a.log)
    g.out("\n#### %s perf_bench %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S %Z"), " ".join(sys.argv[1:])))
    if not g.sync(): sys.exit("no gios prompt")
    res = {"mode": a.mode, "time": time.strftime("%Y-%m-%d %H:%M:%S %Z"), "runs": []}
    if a.mode == "read":
        v = g.read_counters(); show(g, "now", v); res["runs"].append({"v": v, "d": derived(v)})
    elif a.mode == "lines":
        g.cmd("gf 1"); g.cmd("hwfill 00002233"); g.cmd("pf 1"); g.cmd("gf 2")
        g.cmd("hwfill 00002233"); g.cmd("hwcolor 00ffffff")
        for xs in a.x.split(","):
            x0 = int(xs); L = sweeper_lines(x0)
            px = sum(max(abs(x - 10), abs(y - 9)) + 1 for x, y in L)
            g.cmd("sw 3 800000c0")                         # clear + enable (no foh)
            for x, y in L: g.cmd("hwline 10 9 %d %d" % (x, y))
            g.cmd("gs"); time.sleep(0.2)
            g.cmd("sw 0 800000c0")                         # freeze
            v = g.read_counters(); show(g, "lines x=%d (%d lines, %d px expected)" % (x0, len(L), px), v)
            res["runs"].append({"x": x0, "lines": len(L), "px_expected": px, "v": v, "d": derived(v)})
        g.cmd("sw 6 800000c0")
    else:
        g.cmd("sw 7 800000c0")                             # clear + enable + freeze-on-halt
        g.typ("jal 60000000\r")
        g.drain(2.0)
        if a.sweeper == "on": g.typ("z")
        buf, t0, cap = "", time.time(), False
        while time.time() - t0 < a.secs:
            b, _ = g.drain(0.5); buf += b
            if a.capture and not cap and time.time() - t0 > a.secs / 2:
                cap = True
                r = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "capture_frame.sh"), a.capture],
                                   capture_output=True, text=True)
                g.out("\n#### capture %s rc=%d %s\n" % (a.capture, r.returncode, (r.stdout + r.stderr).strip()[-200:]))
        g.typ("q")
        b, ok = g.drain(10.0, "> "); buf += b
        if not ok: g.sync()
        fps = [int(m) for m in re.findall(r"FR: (\d+)", buf)]
        v = g.read_counters(); show(g, "proj7 sweeper=%s %ss" % (a.sweeper, a.secs), v)
        res["runs"].append({"sweeper": a.sweeper, "secs": a.secs, "fps_lines": fps, "v": v, "d": derived(v),
                            "uart_tail": buf[-1500:]})
        g.cmd("sw 6 800000c0")
    if a.json: json.dump(res, open(a.json, "w"), indent=1)

if __name__ == "__main__":
    main()
