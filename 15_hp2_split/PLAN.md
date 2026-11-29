# 14_line_runs plan / analysis (JTAG boot, no Linux)

13's analysis is kept below. 14 implements its first fix (same-row runs); results are in STATUS.md.

## How the GPU drew a line in 13 (RTL, read from rtl/cs150/gpu)
- LineEngine: 5 prep states, then a 2-state Bresenham loop (RUN1/RUN2). Every pixel is handed to
  ScanLineRunner as its own 1-pixel run (col_start == col_finish).
- ScanLineRunner: IDLE -> DDR1 (command + first 16-byte data beat) -> DDR2 (second beat) -> IDLE.
  Each run is one 32-byte masked write (7 of 8 pixels masked off). There are no reads and no
  read-modify-write; it's write-only with byte masks, one command at a time, and no coalescing.
- LE/SLR handshake: 3 clk per pixel at best (RUN1 waits for SLR IDLE). Measured 3.0 clk internal +
  0.19 clk PixelFeeder stalls + ~65 clk per line (GP decode + prep).
- The GPU write port is the RC's lowest-priority path (bypass). The PixelFeeder, I$, D$ and the GP
  command fetch all win over it, and a write pair (DDR1/DDR2) is reserved so it is never split.

## How proj7's sweeper draws (cs150-1245/software/proj_app7/proj7.c, generate_sweeper)
- 7 columns x = sweepX-12 .. sweepX+12 step 4 (only those inside 10..789), each with lines from (10,9)
  to (x, y) for y = startY .. 599 step 16 (38 lines), plus 7 short red vertical lines.
- sweepX = (2*frame & 0x3FF) - 112: one sweep every 512 frames (8.5 s at 60 FPS).
- Left side: steep lines (dy > dx), about 300 px each. Right side: shallow lines about 770 px long, with
  several pixels per row. That's 79 k pixel writes per frame at x=100 vs 184 k at x=700.
- X_RENDER=0: the GPU renders frame N from a DDR command list while the CPU builds N+1, then
  GP_WAIT, then PF_WAIT. A frame misses vsync when GPU time > 16.67 ms.

## Bottleneck (see STATUS.md for numbers)
1. **GPU issue pattern (main):** for lines, memory never pushes back (GPU_ST_GATE = RC_BACKLOG =
   RC_FFULL = 0 in the line benchmark). The GPU asserts a write only about 1.2 of every 3.3 clk per
   pixel; the rest is the LE<->SLR handshake and the second data beat. One 32-byte write per pixel.
2. **PixelFeeder priority (secondary):** about 0.19 clk/px (13-17% of GPU request cycles) lost to
   pixf reads, which take the RC even when the pixel FIFO has plenty of data.
3. **Write bandwidth (close behind):** during long lines the adapter accepts about 470 MB/s of
   writes, with peak queue 23-24 (the backlog gate is at 24) and mean write latency about 33 clk
   (660 ns). 8 outstanding AXI writes / ~550 ns ≈ 470 MB/s, so writes are at the outstanding-count
   limit. FrameFiller fills (8 px per write, 2 clk/write) do hit the gate: GPU_ST_GATE is 35% of
   GPU request cycles with the sweeper off.
4. Latency per request is not the limit for lines: the GPU does not wait on reads, and its writes are
   posted (up to 24 queued).

## 13's estimated gains (worst frame measured: GBUSY_MAX 855 k clk = 17.1 ms; budget 833 k clk = 16.67 ms)
| fix | effect | est. worst frame |
|---|---|---|
| Coalesce same-row pixels into runs in LineEngine (SLR already does multi-chunk runs) | right-side sweeper writes 0.49x (x=700), line clk 2.0x faster (Bresenham model checked against board pixel counts) | ~11.1 ms (60 FPS with margin) |
| Relax pixf priority while its FIFO is above a threshold | recovers ~0.19 clk/px (~6% of GPU busy) | ~16.1 ms (just under) |
| More outstanding AXI writes (8 -> 15) | removes most gate stalls (8.9% of GPU busy with the sweeper on, mostly fills) | ~15.6-16.3 ms |
| Wider path (32-byte write in one RC beat, 2 clk/px) | alone: none (writes already at ~470 MB/s); with 15 outstanding: up to -33% of line time | alone ~17 ms; combined ~13 ms |
| Coalescing + pixf relax | | ~10 ms |

Recommended order: coalescing first (cuts GPU cycles and DDR writes); then more outstanding writes
(helps fills); then pixf relax.

On the other boards (not measured here): the XUPV5 RC talks directly to MIG FIFOs on its own clock
(no 50/100 MHz FIFO crossing, no AXI round trip), which likely avoids the gate/latency share. The
Arty's MIG DDR3 with masked 32-byte writes is likely write-bandwidth bound even for short lines.
These are hypotheses; counters like these would test them on those boards.

## 14: what was done and what it gave
- LineEngine one Bresenham step per clock with a one-entry output register; a run closes when the
  minor axis steps, at the last pixel, or on every pixel of a steep line. ScanLineRunner SOLID_MASK
  for the LineEngine port keeps every pixel's 32-bit value identical to 13.
- Estimated worst frame about 11.1 ms; measured GBUSY_MAX 10.48 ms (13: 17.11 ms). proj7 holds
  60-61 FPS with the sweeper on, missed frames 66 -> 7 (start-up only).
- Synthetic sweeper x=700: 12.09 -> 6.31 ms (1.92x), x=780: 2.06x. Write ratios equal the model.

## Next options (not done)
1. More outstanding AXI writes (8 -> 15): fills still lose 22-35% of GPU request cycles to the gate,
   and the gate now starts to engage on long line runs too (WR_OS_MAX 27-28).
2. pixf relax (skipped in 14, see STATUS.md): needs a second pixel-FIFO threshold.
3. Steep lines stay one write per pixel; worth it only with a column-capable writer and more write
   bandwidth.
4. A 32-byte write in one RC beat (2 clk per write -> 1) once the outstanding limit is raised.
