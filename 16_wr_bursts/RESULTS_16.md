# 16_wr_bursts A/B (2026-11-28, PYNQ-Z2, JTAG boot): 15 HP2 split (b15) vs 16 HP0 write coalescing (c16)

rc_axi_fifo_adapter merges contiguous 32-byte RC writes inside an aligned 128-byte group into one INCR burst (<=16 beats), WR_TMO=6 axi_clk close timeout; S_AXI MAX_BURST_LENGTH 16. Perf counter 28 = AW_BURSTS (beats/AW = 4*AXI_WR/AW_BURSTS).
Sims: simmix 20/20 pass, modes 1-3 pass (sequential writes -> ~97% 16-beat bursts), simhz 4/4 (control catches races). sim slave extended to 16-beat writes.
Timing: FCLK0 WNS +1.089 / WHS +0.016, FCLK1 +0.734 / +0.054 (15: +0.249/+0.031, +0.364/+0.081). LUT 13135 (15: 13247), FF 16012 (15804), BRAM 44 (44). ps7_init identical.

| run | FPS | GPU ms avg/max | GPU busy | GPU wreq lost to pixf | gate | GPU wr/frame | HP0 wr/rd lat clk | beats/AW | HP0 wr/rd MB/s | underflows |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| b15 proj7 sweep on | 60.3 | - | 45.4% | 0.0% | 22.5% | 131k | 56.4 / 33.7 | 4.00 | 254 / 0 | 0 |
| b15 proj7 sweep off | 60.3 | - | 22.9% | 0.0% | 35.0% | 70k | 82.6 / 32.2 | 4.00 | 136 / 0 | 0 |
| b15 stress L0 cpu0 | 61.0 | 3.14 / 3.14 | 19.0% | 0.0% | 38.0% | 60k | 83.5 / 28.3 | 4.00 | 115 / 0 | 0 |
| b15 stress L3 cpu0 | 61.0 | 10.78 / 10.91 | 65.0% | 0.0% | 29.0% | 191k | 64.4 / 35.6 | 4.00 | 373 / 0 | 0 |
| b15 stress L6 cpu0 | 31.0 | 18.41 / 18.61 | 55.5% | 0.0% | 27.0% | 322k | 60.9 / 35.2 | 4.00 | 315 / 0 | 0 |
| b15 stress L9 cpu0 | 21.0 | 26.04 / 26.27 | 52.3% | 0.0% | 26.2% | 453k | 59.4 / 35.4 | 4.00 | 295 / 0 | 0 |
| b15 stress L3 cpu1 | 61.0 | 11.90 / 11.94 | 67.8% | 0.0% | 23.0% | 191k | 64.3 / 48.9 | 4.00 | 388 / 15 | 0 |
| b15 stress L9 cpu1 | 21.0 | 28.12 / 28.17 | 54.7% | 0.0% | 20.1% | 454k | 59.7 / 45.0 | 4.00 | 309 / 13 | 0 |
| c16 proj7 sweep on | 60.3 | - | 40.7% | 0.0% | 0.4% | 131k | 35.4 / 33.0 | 6.47 | 254 / 0 | 0 |
| c16 proj7 sweep off | 60.3 | - | 18.3% | 0.0% | 0.7% | 70k | 40.5 / 30.7 | 12.03 | 136 / 0 | 0 |
| c16 stress L0 cpu0 | 61.0 | 2.41 / 2.41 | 14.5% | 0.0% | 0.0% | 60k | 38.0 / 28.5 | 15.97 | 115 / 0 | 0 |
| c16 stress L3 cpu0 | 61.0 | 9.22 / 9.35 | 55.6% | 0.0% | 0.0% | 191k | 35.1 / 31.4 | 8.25 | 373 / 0 | 0 |
| c16 stress L6 cpu0 | 31.0 | 16.02 / 16.22 | 48.3% | 0.0% | 0.0% | 322k | 34.6 / 31.4 | 7.57 | 315 / 0 | 0 |
| c16 stress L9 cpu0 | 31.0 | 22.82 / 23.04 | 68.8% | 0.0% | 0.0% | 453k | 34.4 / 31.4 | 7.32 | 443 / 0 | 0 |
| c16 stress L3 cpu1 | 61.0 | 9.65 / 9.79 | 58.2% | 0.0% | 0.0% | 191k | 34.9 / 31.6 | 7.66 | 388 / 15 | 0 |
| c16 stress L9 cpu1 | 24.2 | 23.89 / 24.16 | 56.0% | 0.0% | 0.0% | 453k | 34.4 / 31.8 | 6.83 | 360 / 15 | 0 |
