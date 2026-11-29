#!/usr/bin/env python3
"""ab_18.py - regression A/B: 16 (c16, ../16_wr_bursts/hwtest/logs) vs 18 harness (h18, logs/)."""
import json, os, statistics as st
H = os.path.dirname(os.path.abspath(__file__))
D16 = os.path.join(H, "..", "..", "16_wr_bursts", "hwtest", "logs"); D18 = os.path.join(H, "..", "logs")
def row(tag, r, S=None, fps=None):
    v, d = r["v"], r["d"]; c = lambda k: v.get(k) or 0
    cyc = c("CYC") or 1
    o = {"tag": tag, "fps": fps}
    if S:
        S = S[1:] if len(S) > 2 else S
        o.update(fps=st.mean(s["fps"] for s in S), ga=st.mean(s["gpu_avg"] for s in S) / 1000, gm=max(s["gpu_max"] for s in S) / 1000)
    o.update(busy=c("GPU_BUSY") / cyc, gate=c("GPU_ST_GATE") / max(c("GPU_WREQ"), 1), wl=d.get("wr_lat_clk", 0),
             rl=d.get("rd_lat_clk", 0), bpb=4.0 * c("AXI_WR") / max(c("PF_OS_SUM"), 1), wm=d.get("wr_MBps", 0),
             uf=c("UF_EVENTS") & 0x7fffffff, id=c("ID"))
    return o
rows = []
for tag, p in (("16 proj7 sweep on", os.path.join(D16, "c16_proj7_on.json")), ("18 proj7 sweep on", os.path.join(D18, "h18_proj7_sweep.json"))):
    r = json.load(open(p))["runs"][0]; f = [q for q in r["fps_lines"][2:] if q < 200] or [0]
    rows.append(row(tag, r, fps=st.mean(f)))
for tag, p in (("16 stress L9 cpu0", os.path.join(D16, "c16_stress_c0.json")), ("18 stress L9 cpu0", os.path.join(D18, "h18_stress_L9_cpu0.json"))):
    for r in json.load(open(p))["runs"]:
        if r["level"] == 9: rows.append(row(tag, r, r["S"]))
print("| run | FPS | GPU ms avg/max | GPU busy | gate | HP0 wr/rd lat clk | beats/AW | HP0 wr MB/s | underflows | perf ID |")
print("|---|---:|---:|---:|---:|---:|---:|---:|---:|---|")
for x in rows:
    print("| %s | %.1f | %s | %.1f%% | %.1f%% | %.1f / %.1f | %.2f | %d | %d | %08x |" % (x["tag"], x["fps"],
          ("%.2f / %.2f" % (x["ga"], x["gm"])) if "ga" in x else "-", 100 * x["busy"], 100 * x["gate"], x["wl"], x["rl"],
          x["bpb"], x["wm"], x["uf"], x["id"]))
