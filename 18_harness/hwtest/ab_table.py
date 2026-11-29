#!/usr/bin/env python3
"""ab_table.py - A/B table: 15 (b15, ../15_hp2_split/hwtest/logs) vs 16 (c16, hwtest/logs)."""
import json, os, statistics as st
H = os.path.dirname(os.path.abspath(__file__))
DIRS = {"b15": os.path.join(H, "..", "..", "15_hp2_split", "hwtest", "logs"), "c16": os.path.join(H, "logs")}
def ld(n):
    p = os.path.join(DIRS[n[:3]], n); return json.load(open(p)) if os.path.exists(p) else None
def row(tag, r, S=None):
    v, d = r["v"], r["d"]; c = lambda k: v.get(k) or 0
    cyc = c("CYC") or 1
    out = {"tag": tag}
    if S:
        S = S[1:] if len(S) > 2 else S
        out.update(fps=st.mean(s["fps"] for s in S), gpu_avg_ms=st.mean(s["gpu_avg"] for s in S) / 1000,
                   gpu_max_ms=max(s["gpu_max"] for s in S) / 1000)
    fr = max(c("FRAMES"), 1)
    out.update(gpu_busy=c("GPU_BUSY") / cyc, st_pixf=c("GPU_ST_PIXF") / max(c("GPU_WREQ"), 1),
               st_gate=c("GPU_ST_GATE") / max(c("GPU_WREQ"), 1), gwr_per_frame=c("GPU_WR") / fr,
               wr_lat=d.get("wr_lat_clk", 0), rd_lat=d.get("rd_lat_clk", 0),
               bpb=(4.0 * c("AXI_WR") / c("PF_OS_SUM")) if (c("ID") == 0x16FE0001 and c("PF_OS_SUM")) else 4.0,
               uf=c("UF_EVENTS") & 0x7fffffff, hp2err=c("UF_EVENTS") >> 31, missed=c("MISSED"),
               wr_MBps=d.get("wr_MBps", 0), rd_MBps=d.get("rd_MBps", 0))
    return out
rows = []
for b in ("b15", "c16"):
    for m in ("on", "off"):
        j = ld("%s_proj7_%s.json" % (b, m))
        if j:
            r = j["runs"][0]; f = [q for q in r["fps_lines"][2:] if q < 200] or [0]
            x = row("%s proj7 sweep %s" % (b, m), r); x.update(fps=st.mean(f), fmin=min(f)); rows.append(x)
    for cpu in (0, 1):
        j = ld("%s_stress_c%d.json" % (b, cpu))
        if j:
            for r in j["runs"]: rows.append(row("%s stress L%d cpu%d" % (b, r["level"], cpu), r, r["S"]))
f = lambda x, p=1: "-" if x is None else ("%.*f" % (p, x))
print("| run | FPS | GPU ms avg/max | GPU busy | GPU wreq lost to pixf | gate | GPU wr/frame | HP0 wr/rd lat clk | beats/AW | HP0 wr/rd MB/s | underflows |")
print("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
for x in rows:
    print("| %s | %s | %s | %.1f%% | %.1f%% | %.1f%% | %dk | %s / %s | %s | %d / %d | %d%s |" % (
        x["tag"], f(x.get("fps")), ("%s / %s" % (f(x["gpu_avg_ms"], 2), f(x["gpu_max_ms"], 2))) if "gpu_avg_ms" in x else "-",
        100 * x["gpu_busy"], 100 * x["st_pixf"], 100 * x["st_gate"], x["gwr_per_frame"] / 1000,
        f(x["wr_lat"]), f(x["rd_lat"]), f(x["bpb"], 2), x["wr_MBps"], x["rd_MBps"], x["uf"], " ERR" if x["hp2err"] else ""))
