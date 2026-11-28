# 14_line_runs status (JTAG boot, no Linux)

Board: PYNQ-Z2 in JTAG boot mode, `xsct jtag_boot.tcl` (ps7_init, fpga, ps7_post_config), gios over the
Pmod UART. No SD card, no Linux. proj7 starts from the X6 BRAM with `jal 60000000`.

## Build (../build/line_runs/line_runs.bit, pblock + timing flow from 12)
- Timing met: FCLK1 (50 MHz) WNS +0.726 ns, FCLK0 (100 MHz) +1.420 ns, pix +10.87 ns, WHS +0.016 ns
  (13: +0.625 / +1.020 / +13.09 / +0.008).
- Utilization: 12,094 LUT, 13,897 FF, 42 BRAM, 13 DSP (13: 12,026 / 13,876 / 42 / 13).

## Sims
- simeq (new): 13 vs 14 LineEngine + ScanLineRunner, byte framebuffers, random FIFO back-pressure.
  Line set per seed: 1-px, 2-px, screen edges, diagonals, 45 deg, both sides of every octant
  boundary, x%8 chunk boundaries, short runs, runs of exactly 8, max (1023) coordinates, proj7's
  sweeper sets at x = 100/270/440/610/780, then random lines (1/4 over the full 10-bit range).
  Colours random, every third with top byte 0.
  | seed | lines | back-pressure | 13 writes | 14 writes | 14/13 clocks | result |
  |---|---|---|---|---|---|---|
  | 1 | 3,388 | 3/8 | 1,386,137 | 908,013 (0.655x) | 0.659x | EQUIV_PASS |
  | 2 | 3,388 | 3/8 | 1,387,006 | 901,602 (0.650x) | 0.655x | EQUIV_PASS |
  | 3 | 3,388 | 0 | 1,374,328 | 900,731 (0.655x) | 0.677x | EQUIV_PASS |
  | 4 | 3,388 | 6/8 | 1,380,914 | 904,959 (0.655x) | 0.653x | EQUIV_PASS |
  | 5 | 3,388 | 7/8 | 1,381,269 | 895,925 (0.649x) | 0.647x | EQUIV_PASS |
  Identical bytes per line and identical final framebuffers in all 16,940 lines. `make simeq`
  (3 seeds, EQ_NRAND=500) also passes.
- simsys TB_PASS (41-px hwline = 6 GPU writes, pixels read back from DDR), simperf 3/3, simhz 4/4
  (control catches the race), simmix 20/20, simthru 549 / 544 MB/s, simprio 12-RC run unchanged
  (11 RC reference: worst pixf 1832 clk).

## Board: synthetic proj7 sweeper (perf_bench.py lines; hwline from (10,9) to each sweeper point)
| sweep x | px | GPU writes 13 -> 14 | GPU busy 13 -> 14 | clk/px 13 -> 14 | speedup | pixf stall clk/px | gate / backlog cyc | wr lat | wr OS max |
|---|---|---|---|---|---|---|---|---|---|
| 100 | 79,122 | 79,122 -> 77,018 (0.97x) | 5.42 -> 5.28 ms | 3.42 -> 3.34 | 1.03x | 0.19 | 0 / 0 | 32.6 | 24 |
| 300 | 97,234 | 97,234 -> 79,278 (0.82x) | 6.56 -> 5.47 ms | 3.37 -> 2.81 | 1.20x | 0.16 | 0 / 0 | 32.7 | 23 |
| 500 | 132,847 | 132,847 -> 83,658 (0.63x) | 8.84 -> 5.81 ms | 3.33 -> 2.19 | 1.52x | 0.13 | 6 / 17 | 33.6 | 26 |
| 700 | 183,806 | 183,806 -> 90,065 (0.49x) | 12.09 -> 6.31 ms | 3.29 -> 1.72 | 1.92x | 0.10 | 52 / 84 | 35.1 | 27 |
| 780 (6 cols) | 175,332 | 175,332 -> 79,404 (0.45x) | 11.49 -> 5.59 ms | 3.28 -> 1.59 | 2.06x | 0.09 | 25 / 52 | 35.3 | 28 |
Write ratios match 13's coalescing model exactly (0.97 / 0.82 / 0.63 / 0.49 / 0.45). Per write the GPU
still takes about 3.4-3.5 clk; the backlog gate now just starts to engage on the longest lines.

## Board: proj7 (perf_bench.py proj7; window = clear .. 'q', frozen by freeze-on-halt)
| | off 13 | off 14 | on 13 | on 14 |
|---|---|---|---|---|
| FPS per second | 60-61 | 60-61 | 60, dips to 46-57 once per sweep | **60-61 throughout (43 s, 5 sweeps)** |
| frames / vsyncs / missed | 1334 / 1340 / 6 | 1451 / 1458 / 7 | 2483 / 2549 / 66 | 2602 / 2609 / **7** |
| GPU busy per frame mean / max | 4.21 / 4.27 ms | 4.21 / 4.27 ms | 10.10 / 17.11 ms | 8.08 / **10.48 ms** |
| GPU writes per frame | 70 k | 70 k | 162 k | 130 k |
| GPU clk per write | 2.99 | 2.99 | 3.11 | 3.11 |
| request cycles lost: pixf / CPU+GP / gate | 9.7 / 1.6 / 34.7% | 9.7 / 1.6 / 34.6% | 13.1 / 0.8 / 18.7% | 12.4 / 1.0 / 22.3% |
| RC_BACKLOG | 6.5% | 6.5% | 6.3% | 6.5% |
| mean write / read latency | 78 / 51 clk | 78 / 51 clk | 53 / 52 clk | 59 / 52 clk |
The 7 missed frames are start-up (the same with the sweeper off). Sweeper off is unchanged: that frame
is fills plus short steep lines. With the sweeper on, the worst GPU frame is 10.48 ms of the 16.67 ms
budget (37% margin; 13 was 2.6% over).

## Board stages (final bitstream, logs hwtest/logs/d14_*)
| stage | result | resync (gs 23:16) |
|---|---|---|
| JTAG loader (fresh boot) | readback OK, 1061 words 271 ms; jal -> 00000020 x2, ac408670 (= 12) | - |
| elip alone (fresh boot) | PASS | 0 -> 0 |
| banner | gios prompt | 0 |
| icache / dcache | done, as 12/13 | - |
| pixfeed / pixfeed_stress | OK | 0 -> 0 / 0 -> 0 |
| gpu | done | 0 -> 0 |
| gpu_stress 30 rounds | PASS | 0 -> 0 (34 gs), no fault |
| elipbig after gpu_stress | FAIL: 2 of 36 lw reads stale (10400000, 1052c640 still hold gpu_stress's red diagonal from its own lw of those words); all 600 row checksums match | 0 -> 0 |
| elipbig (fresh boot) | PASS | 0 -> 0 |

## Same draws on 13 and 14 (hwtest/scene_check.py, fresh JTAG boot of each bitstream)
Frame 1 filled, then 3 x 7 x 38 proj7 sweeper lines (x = 100, 700, 780; colours with and without a
top byte) and 64 fixed pseudo-random lines, then a gios XOR checksum of every row's 800 pixels:
all 600 row checksums identical (575 distinct values), and the HDMI captures capture/scene13.png and
capture/scene14.png are pixel-identical (max difference 0). proj7 captures: capture/p14_proj7_off.png,
capture/p14_proj7_sweep.png (13's are in ../13_gpu_perf/capture/).

## Optional pixf relax: skipped
The PixelFeeder already requests only while its pixel FIFO is below prog_full (448 of 512). A
"well filled, let others go first" level needs a second FIFO threshold: a FIFO Generator IP change
(prog_empty / data count) or a new data-count crossing out of the pixel-clock domain, plus edits
to PixelFeeder (kept unedited since 11) and the RC. That is not cheap, and underruns show on screen.
With runs, the pixf cost dropped to 0.09-0.13 clk/px on long lines (13: 0.19). proj7 already has
37% margin. So it is not worth the risk now. Pixf share of GPU request cycles is still about 12-17%,
so this remains an option for a heavier GPU workload.

## Open issues
- CPU caches are not coherent with GPU or JTAG writes (cs150 behaviour). elipbig run right after
  gpu_stress reads two lines gpu_stress had cached.
- Steep lines are still one write per pixel (the SLR is row based); column runs would need a
  column-capable write unit and memory is near its write limit anyway.
- simeq copies 13's LineEngine/ScanLineRunner from ../13_gpu_perf (read only); 14 depends on 13
  being present. The 13 copy's SLR arbiter blocks are made always_comb for Icarus time-0 only.
