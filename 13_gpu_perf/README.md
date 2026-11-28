# 13_gpu_perf: where proj7's sweeper frame time goes (JTAG boot, no Linux)

12_mem_harden plus memory-system performance counters (`rtl/perf_counters.v`), used to find out why
proj7 drops below 60 FPS when the sweeper lines are on and the sweeper is near the right side.

Board jumper: **JTAG boot** (not SD card). No ARM program, no Linux: `jtag_boot.tcl` runs ps7_init,
loads the bitstream, runs ps7_post_config. PYNQ cable only (`*1234-tulA*`); never the XUPV5.

    make overlay                          # Vivado 2019.1 -> ../build/gpu_perf/gpu_perf.bit
    xsct jtag_boot.tcl                    # boot the PYNQ (gios prompt on the Pmod UART, 115200)
    hwtest/perf_bench.py lines --x 100,300,500,700,780   # synthetic proj7 sweeper per position
    hwtest/perf_bench.py proj7 --sweeper on --secs 40 --capture capture/x.png
    hwtest/perf_bench.py read             # dump all counters
    make sim                              # simsys simperf simhz simmix simthru;  make simprio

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
