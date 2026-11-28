# 13_gpu_perf status (JTAG boot, no Linux)

Board: PYNQ-Z2 in JTAG boot mode, `xsct jtag_boot.tcl` (ps7_init, fpga, ps7_post_config), gios over the
Pmod UART. No SD card, no Linux. proj7 starts from the X6 BRAM with `jal 60000000`.

## Build (../build/gpu_perf/gpu_perf.bit, pblock + timing flow from 12)
- Timing met: FCLK1 (50 MHz) WNS +0.625 ns, FCLK0 (100 MHz) +1.020 ns, pix +13.09 ns, WHS +0.008 ns.
  Worst 50 MHz path is the CPU D$ -> MMIO path as before, not the counters. 12 had +1.008 / +1.055.
- Utilization: 12,026 LUT, 13,876 FF, 42 BRAM, 13 DSP (12: 11,485 / 12,717 / 42 / 13).

## Sims
- simsys TB_PASS: gios reads the counters over MMIO (ID 13fe0001, clear, GPU_WR = 41 for a 41-px
  hwline, AXI_WR / WR_OS_SUM sane, freeze-on-halt and its disarm).
- simperf 3/3 (random events vs reference model, enable/clear, 48-bit sum carry).
- simhz 4/4, simmix 20/20, simthru 549 / 544 MB/s, simprio worst pixf 203 clk (11 RC: 1832).

## Board: synthetic proj7 sweeper (perf_bench.py lines; hwline from (10,9) to each sweeper point)
| sweep x | px (= GPU_WR) | GPU busy | clk/px | pixf stall clk/px | gate/backlog/ffull | wr lat clk | wr OS max |
|---|---|---|---|---|---|---|---|
| 100 | 79,122 | 5.42 ms | 3.43 | 0.20 | 0 / 0 / 0 | 32.6 | 23 |
| 300 | 97,234 | 6.56 ms | 3.37 | 0.19 | 0 / 0 / 0 | 32.8 | 24 |
| 500 | 132,847 | 8.84 ms | 3.33 | 0.20 | 0 / 0 / 0 | 33.1 | 23 |
| 700 | 183,806 | 12.09 ms | 3.29 | 0.19 | 0 / 0 / 0 | 33.1 | 23 |
| 780 (6 cols) | 175,332 | 11.49 ms | 3.28 | 0.19 | 0 / 0 / 0 | 33.0 | 23 |
Read latency about 8 clk with only pixf reads. About 65 clk of overhead per line (GP decode + LE prep).

## Board: proj7 (perf_bench.py proj7; window = clear .. 'q', frozen by freeze-on-halt)
| | sweeper off (22 s) | sweeper on (41 s) |
|---|---|---|
| FPS per second | 60-61 | 60, dips to 46-57 once per sweep (~8.5 s) |
| frames / vsyncs / missed | 1334 / 1340 / 6 (start-up) | 2483 / 2549 / 66 |
| GPU busy per frame (mean / max) | 4.21 / 4.27 ms | 10.1 / **17.11 ms** (budget 16.67) |
| GPU writes per frame | 70 k | 162 k |
| GPU clk per write | 2.99 | 3.11 |
| request cycles lost: pixf / CPU+GP / gate | 9.7% / 1.6% / 34.7% | 13.1% / 0.8% / 18.7% |
| RC_BACKLOG / RC_FFULL | 6.5% / 0 | 6.3% / 0 |
| DDR write / read MB/s (window average) | 136 / 116 | 307 / 116 |
| mean write / read latency | 78 / 51 clk | 53 / 52 clk |
| peak outstanding wr / rd | 33 / 17 | 33 / 17 |

Captures: capture/p13_proj7_off.png, capture/p13_proj7_sweep.png, capture/p13b_proj7_sweep.png.

## Conclusion (details and fix estimates in PLAN.md)
Long sweeper lines are limited by the GPU's issue pattern: one 32-byte masked write per pixel at about
3.3 clk per pixel, with no memory back-pressure. PixelFeeder priority costs about 6%. DDR writes are
close behind (about 470 MB/s at the 8-outstanding limit), and fills do hit the backlog gate. The worst
frame is only 2.6% over budget. Coalescing same-row pixels is the biggest win (about 2x on right-side
lines, worst frame about 11 ms).
