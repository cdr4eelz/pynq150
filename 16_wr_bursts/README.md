# 14_line_runs: GPU lines as same-row runs (JTAG boot, no Linux)

13_gpu_perf plus one GPU change: the LineEngine merges consecutive same-row pixels of a line into a
single ScanLineRunner run, so a shallow line costs one 32-byte masked write per 8-pixel chunk per
row instead of one per pixel. The pixels drawn are bit-identical to 13 (same Bresenham pixels,
endpoints, colours and clipping), shown by `make simeq` and by an on-board framebuffer comparison.
13 found that proj7's long sweeper lines were limited by the GPU issuing one write per pixel
(about 3.3 clk per pixel); see STATUS.md for the before/after numbers.

Board jumper: **JTAG boot** (not SD card). No ARM program, no Linux: `jtag_boot.tcl` runs ps7_init,
loads the bitstream, runs ps7_post_config. PYNQ cable only (`*1234-tulA*`); never the XUPV5.

    make overlay                          # Vivado 2019.1 -> ../build/line_runs/line_runs.bit
    xsct jtag_boot.tcl                    # boot the PYNQ (gios prompt on the Pmod UART, 115200)
    hwtest/perf_bench.py lines --x 100,300,500,700,780   # synthetic proj7 sweeper per position
    hwtest/perf_bench.py proj7 --sweeper on --secs 40 --capture capture/x.png
    hwtest/perf_bench.py read             # dump all counters
    hwtest/scene_check.py cmds            # fixed line scene + per-row framebuffer XOR (compare builds)
    make sim                              # simsys simperf simeq simhz simmix simthru;  make simprio

## What changed from 13
- `rtl/cs150/gpu/LineEngine.v`: the 2-state per-pixel loop (RUN1/RUN2, one SLR handshake per pixel)
  is replaced by MH_STEP, one Bresenham step per clock, plus a one-entry output register. A run is
  closed when the minor axis steps, at the last pixel, or on every pixel of a steep line (the SLR is
  row based, so steep lines stay one pixel per run). Stepping overlaps with the SLR writing the
  previous run; MH_DRAIN hands over the last run. Prep states and the GP-facing ports are unchanged.
- `rtl/cs150/gpu/ScanLineRunner.v`: new `SOLID_MASK` parameter. For an SLR whose bit is set, runs are
  drawn solid in the edge colour (interior pixels = edge colour, fill forced on), so a run's pixels
  carry exactly the 32-bit colour 13 wrote pixel by pixel, including the top byte. Without it, the
  SLR would skip interior pixels whenever the colour's top byte is 0, as most proj7 colours are.
- `rtl/cs150/gpu/GPU.v`: SOLID_MASK = LineEngine's SLR only (FrameFiller, ElipseEngine and
  RectangleEngine paths unchanged).
- `sim/tb_line_equiv.v` + `make simeq`: 13's and 14's LineEngine/ScanLineRunner side by side on the
  same lines under random FIFO back-pressure; per-line written bytes and the final framebuffers
  must match. `sim/tb_sys.v`: the 41-pixel hwline is now 6 GPU writes (13: 41).
- The perf counters are unchanged (ID still 0x13FE0001).

## Perf counters (MMIO, CPU clock domain, 50 MHz)

| addr | reg | access |
|---|---|---|
| 0x800000C0 | PERF_CTRL | W: bit0 clear (pulse), bit1 enable, bit2 freeze-on-halt. R: {foh, en, 0}. Reset: en=1, foh=1 |
| 0x800000C4 | PERF_SEL  | R/W counter index 0..31 |
| 0x800000C8 | PERF_DATA | R counter[PERF_SEL] (3 clk after a PERF_SEL write) |

Freeze-on-halt: a HALT_VAL write (proj7's `q` runs HALT) clears enable, so a proj7 run's window ends
exactly when it quits and gios can read the counters afterwards. From gios: `sw 7 800000c0`
(clear, enable, arm), ..., `sw 3 800000c4`, `lw 800000c8`.

| # | name | counts |
|---|---|---|
| 0 | CYC | cycles enabled |
| 1 | GPU_BUSY | cycles GPU not ready |
| 2 | GPU_WREQ | cycles the GPU's write port (SLR, RC bypass path) asserts a command |
| 3 | GPU_WR | GPU 32-byte masked writes accepted |
| 4/5/6 | GPU_ST_PIXF / _CPU / _GATE | GPU_WREQ cycles lost to the PixelFeeder / to I$, D$, GP fetch / to ff_full or caf_backlog |
| 7/8 | GPU_RD / PIXF_RD | GP command-fetch reads / PixelFeeder reads accepted |
| 9/10 | CPU_RD / CPU_WR | I$+D$ reads / writes accepted |
| 11/12 | RC_BACKLOG / RC_FFULL | cycles caf_backlog / adapter caf or wdf full |
| 13/14 | AXI_WR / AXI_RD | commands into the adapter (= AXI bursts) |
| 15/16 (+26/27 hi) | WR_OS_SUM / RD_OS_SUM | 48-bit sums of outstanding commands per cycle; latency = sum / count |
| 17/18 | WR_OS_MAX / RD_OS_MAX | peak outstanding (includes mig_caf queueing) |
| 19 | FRAMES | PF_FRAME writes (software frame swaps) |
| 20/21 | FRAME_LAST / FRAME_MAX | clk between PF_FRAME writes |
| 22/23 | VSYNC / MISSED | display frames / display frames with no PF_FRAME write |
| 24/25 | GBUSY_LAST / GBUSY_MAX | GPU busy clk per software frame |
| 31 | ID | 0x13FE0001 |

Latency is measured on the clk side, from acceptance into mig_caf to the synced B/RLAST, so it includes
queueing in mig_caf and 2-3 clk of CDC. See STATUS.md for the measurements and PLAN.md for the fixes.
