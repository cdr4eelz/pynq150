# 18_harness status

## Build (Vivado 2019.1, ../build/harness/harness.bit), vs 16_wr_bursts
| | 18 | 16 |
|---|---|---|
| FCLK1 WNS / WHS | +0.326 / +0.023 ns | +0.734 / +0.054 |
| FCLK0 WNS / WHS | +0.337 / +0.022 ns | +1.089 / +0.016 |
| LUT / LUTRAM / FF | 16,642 / 2,005 / 18,629 | 13,135 / 1,416 / 16,012 |
| BRAM / DSP | 44 / 13 | 44 / 13 |

Timing is met with less slack. The extra LUTs come from the GP0 path (SmartConnect AXI3->Lite plus
rst_1) and the harness (FIFOs, UART tap, register decode). The CDC report matches 16 apart from one
more safe fpga0->fpga1 endpoint. ps7_init is identical to 16's.

## Sims
- `make simharness`: TB_PASS. It covers:
  - the discovery table, unmapped space reads 0 and ignores writes, and no hangs
  - perf ID and counting
  - the mailbox in both directions
  - START at a DDR entry
  - stale mailbox: with AUTO=1 the new CMD is seen; with AUTO=0 the stale one is (control)
  - an invalidate command while held
  - I$ invalidate after patching code
  - gios restart
  - UART inject-only, pin blocked, TX suppress, merge from the host, and transparent mode
- simsys (tb_sys +nogpu): gios and the commands pass. The 4 PF/gs checks also fail on an unmodified
  copy of 16 (see the report), so they are not caused by the harness.

## Board
- `./run.sh autograde`: PROGRESS 4/4, with no kick.py and the same region every run (each START
  swept the caches). memwalk took 14.7 ms.
- Cache control: `cache auto 0`, then `check 0` and `check 1`, gives the stale-CMD diagnostic;
  with `cache auto 1` the check passes.
- UART:
  - Injecting `lw 800000c8` returns `18fe0001` in the sniff.
  - `ustart 10200000` (jal through the injected UART) runs check 0, RESULT 0x600d0000.
  - In inject-only plus suppress mode, the reply is captured and not sent to the pin.
  - In pass mode, the host on ttyUSB2 (perf_bench, gios_uart) works as before, including while the
    ARM console runs.
- No FPS regression (hwtest/ab_18.py, logs/ab_18.md):

| run | FPS | GPU ms avg/max | HP0 wr lat clk | HP0 wr MB/s | underflows |
|---|---:|---:|---:|---:|---:|
| 16 proj7 sweep on | 60.3 | - | 35.4 | 254 | 0 |
| 18 proj7 sweep on | 60.3 | - | 35.4 | 254 | 0 |
| 16 stress L9 cpu0 | 31.0 | 22.82 / 23.04 | 34.4 | 443 | 0 |
| 18 stress L9 cpu0 | 31.0 | 22.82 / 23.10 | 34.4 | 443 | 0 |
