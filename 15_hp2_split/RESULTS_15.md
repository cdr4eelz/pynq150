# 15_hp2_split A/B (2026-11-28, PYNQ-Z2, JTAG boot): test 14 (a14) vs HP2 split (b15)

PixelFeeder reads on S_AXI_HP2 via rtl/hp2_reader.v (4x64-bit INCR, <=8 outstanding, XPM async FIFOs).
Stress app: ../../cs150-1245/software/stress (X5 dmem, gios file 50000000 + jal 50000000). Logs/json: hwtest/logs, captures: capture/.
PF latency counter (28) wraps at 32 bits over these windows and is left out.

| run | FPS | GPU ms avg/max | GPU busy | GPU wreq lost to pixf | gate | GPU wr/frame | HP0 wr/rd lat clk | HP0 wr/rd MB/s | underflows |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| a14 proj7 sweep on | 60.3 | - | 49.3% | 12.4% | 22.2% | 131k | 59.1 / 52.6 | - | 254 / 115 | 0 |
| a14 proj7 sweep off | 60.3 | - | 25.3% | 9.7% | 34.8% | 70k | 78.5 / 50.9 | - | 136 / 115 | 0 |
| a14 stress L0 cpu0 | 61.0 | 3.44 / 3.45 | 20.8% | 9.2% | 37.2% | 60k | 79.4 / 49.2 | - | 115 / 115 | 0 |
| a14 stress L3 cpu0 | 61.0 | 11.87 / 12.02 | 71.6% | 12.9% | 28.3% | 191k | 64.0 / 65.2 | - | 373 / 115 | 0 |
| a14 stress L6 cpu0 | 31.0 | 20.11 / 20.34 | 60.6% | 12.7% | 26.3% | 322k | 61.7 / 58.8 | - | 315 / 115 | 0 |
| a14 stress L9 cpu0 | 21.0 | 28.40 / 28.67 | 57.1% | 12.7% | 25.6% | 453k | 60.3 / 57.4 | - | 295 / 115 | 0 |
| a14 stress L3 cpu1 | 31.0 | 13.83 / 13.92 | 38.0% | 12.3% | 22.1% | 191k | 66.3 / 55.3 | - | 194 / 123 | 0 |
| a14 stress L9 cpu1 | 21.0 | 33.07 / 33.23 | 60.4% | 12.1% | 19.3% | 453k | 63.1 / 59.8 | - | 309 / 129 | 0 |
| b15 proj7 sweep on | 60.3 | - | 45.4% | 0.0% | 22.5% | 131k | 56.4 / 33.7 | 4.8 | 254 / 0 | 0 |
| b15 proj7 sweep off | 60.3 | - | 22.9% | 0.0% | 35.0% | 70k | 82.6 / 32.2 | 13.7 | 136 / 0 | 0 |
| b15 stress L0 cpu0 | 61.0 | 3.14 / 3.14 | 19.0% | 0.0% | 38.0% | 60k | 83.5 / 28.3 | 1.6 | 115 / 0 | 0 |
| b15 stress L3 cpu0 | 61.0 | 10.78 / 10.91 | 65.0% | 0.0% | 29.0% | 191k | 64.4 / 35.6 | 4.0 | 373 / 0 | 0 |
| b15 stress L6 cpu0 | 31.0 | 18.41 / 18.61 | 55.5% | 0.0% | 27.0% | 322k | 60.9 / 35.2 | 3.6 | 315 / 0 | 0 |
| b15 stress L9 cpu0 | 21.0 | 26.04 / 26.27 | 52.3% | 0.0% | 26.2% | 453k | 59.4 / 35.4 | 3.5 | 295 / 0 | 0 |
| b15 stress L3 cpu1 | 61.0 | 11.90 / 11.94 | 67.8% | 0.0% | 23.0% | 191k | 64.3 / 48.9 | 4.2 | 388 / 15 | 0 |
| b15 stress L9 cpu1 | 21.0 | 28.12 / 28.17 | 54.7% | 0.0% | 20.1% | 454k | 59.7 / 45.0 | 3.7 | 309 / 13 | 0 |
