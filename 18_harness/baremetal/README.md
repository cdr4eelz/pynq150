# 17_baremetal: bare-metal ARM console and autograder prototype (PYNQ-Z2, JTAG boot)

Cortex-A9 core 0 runs a small console over PS UART0 (onboard USB-UART) and grades MIPS test programs on the
PL of the 16_wr_bursts bitstream (perf ID `0x16FE0001`; change `PERF_ID` in `arm/main.c` and the default bitstream in `run_baremetal.tcl` for another build).
Prototype for `../course/autograder.md` and `../course/harness.md`. Everything is a proposal; nothing is committed.

## Files

| File | What |
|---|---|
| `arm/start.S`, `arm/link.ld` | reset entry, exception table (reports to UART + log), I-cache on; links at DDR `0x00100000` |
| `arm/main.c` | console, harness enumeration + driver table, loader hook, autograder table, scoring |
| `mips/grader_tests.c`, `mips/link.ld` | MIPS test image (mips1, big endian, no mul/div), position independent: smoke, memwalk, hang. Entered by gios `jal ADDR` (`jalr v0`), finds its own base from v0 |
| `tools/bin2words.py` | binary to gios hex and `arm/mips_image.h` (embedded image) |
| `run_baremetal.tcl` | xsct: rst, `ps7_init`, program PL, `ps7_post_config`, `dow arm/grader.elf`, `con`, optional log polling |
| `kick.py` | host stand-in for the missing ARM-to-PL UART path (types `jal 10200000` at gios on the Pmod UART) |
| `run.sh` | runs kick.py + xsct `--autorun` and logs to `logs/` |

Build: `make` (ARM: Vivado SDK 2019.1 `arm-none-eabi-gcc`; MIPS: `mips-linux-gnu-gcc`). To check the register-level harness backends compile,
build `arm/main.c` with `-DHARNESS_HW=1` (compiles clean; no RTL to run them against yet).

## Serial ports (PYNQ cable 1234-tulA only; never ttyUSB3 = XUPV5)

| Port | Device | Used for |
|---|---|---|
| `/dev/serial/by-id/usb-Xilinx_TUL_1234-tul-if01-port0` (ttyUSB1) | onboard FT2232 channel B = PS UART0 | ARM console, scorecard |
| `/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AV0KR19T-if00-port0` (ttyUSB2) | Pmod USBUART on JA = PL UART | gios, the host kick |

## Run

```
./run.sh autograde      # kick.py (waits for the console's READY line) + xsct run_baremetal.tcl --autorun --wait 240
./run.sh boot           # bring up the PL and start the console only, then use a terminal on the PS UART (115200 8N1)
```

Needs: board in JTAG boot mode, `hw_server` on :3121, nothing else driving the PYNQ. The console keeps running on
core 0 after xsct exits.

Console: `help info harness reset load loadenc start wait test grade mbox counters mem cmem`.

## What the ARM can and cannot do with this bitstream

The PL has no `M_AXI_GP0` and no UART-inject register, so the ARM cannot read PL registers or type into gios.
It can: hold and release the PL reset (SLCR `FPGA_RST_CTRL`), write the DDR the MIPS uses (word-swapped per 16-byte
beat), poll results the MIPS writes to a DDR mailbox, checksum DDR, and time out and reset a hung student design.
The MIPS test image reads the perf counters through its own MMIO and dumps them into the mailbox, which is the
ARM's only view of them. The remaining gap, starting the MIPS, is filled by `kick.py`. The harness proposal
(`../course/harness.md`) closes both gaps with a GP0 block.

## Autograder table (`tests[]` in main.c)

| # | test | expects |
|---|---|---|
| 0 | smoke: loop, MMIO, mailbox, a store through the D$ | RESULT `0x600D0000`, CHECK `0x018E`, counters frozen, ID matches |
| 1 | memwalk: fill 64 KiB with xorshift, verify, copy | ARM re-verifies both 64 KiB buffers in DDR and the checksum; counters sane |
| 2 | hang: infinite loop after STATUS=1 | ARM timeout is the PASS; PL reset recovers |
| 3 | smoke again | proves reset-and-reload recovery after the hang |

## Board result (2026-11-28, PYNQ-Z2, JTAG boot, 16_wr_bursts bitstream, `./run.sh autograde`)

`logs/run3_stdout.txt` has the full run. Scorecard 4/4:

| # | result | notes |
|---|---|---|
| 0 smoke | PASS | mailbox magic/result/checksum, counters frozen by the HALT write (PERF_CTRL reads 4), ID `0x16FE0001` |
| 1 memwalk | PASS | ARM verified 2 x 16384 words in DDR plus the checksum; MIPS 14.7 ms, 32768 RC writes, 4108 reads, wr lat 30 clk, rd lat 31 clk |
| 2 hang | PASS | MIPS never posts done; ARM times out after 3 s as expected and resets the PL |
| 3 smoke | PASS | the next run after the hang works: reset and reload recover |

The console on PS UART0 (`logs/console_session.log`) answered `info`, `harness`, `counters`, `mbox`, `mem`, `reset` over the onboard USB-UART.

## Findings worth keeping

1. **PL reset does not flush the MIPS caches.** The cs150 `Cache.v` tag BRAM only has its output register tied to `rst`; its
   contents survive. The first full run failed because tests 1-3 read the previous run's mailbox line (CMD = 0). The prototype
   works around it by giving every run a fresh 256 KiB region (`g_base`, 8 regions per bitstream load; the app refuses a ninth).
   The real fix belongs in the shell: the harness RESET feature should invalidate the I$/D$ tags (a sweep after reset), see `../course/harness.md`.
2. **The ARM has no way to start the MIPS** with this bitstream (no GP0, no UART-inject); `kick.py` does it from the host,
   with the per-run entry address taken from the console's READY line.
3. **Write-through stores do not coalesce** in the 16 adapter: sequential word stores from the CPU give about one AW burst per
   store (`AXI_WR / AW_BURSTS` = 0.99); the burst win in test 16 is for the GPU's 32-byte writes.
4. ttyUSB1 is the onboard USB-UART (by-id `Xilinx_TUL_1234-tul-if01`), not an Arty port; ttyUSB3 (XUPV5) was never opened.
5. The exception table caught a real bug in the first run (a driver called before the harness table existed): it prints the type and `lr` on the PS UART.

After the run the board was left with the PL released: gios answers on the Pmod UART (`lw 800000c8` = `16fe0001`), the ARM console is
still running on core 0.
