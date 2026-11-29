# 18_harness: AXI-Lite harness slave on PS M_AXI_GP0 (JTAG boot, no Linux)

16_wr_bursts plus a harness: an AXI-Lite slave that lets the ARM control and observe the student's
MIPS system. 16 is untouched. The register maps and the discovery table are specified in
`../course/harness.md` (v1.0, the implemented version).

Board jumper: **JTAG boot**. PYNQ cable only (`*1234-tulA*`); never the XUPV5.

    make overlay                    # Vivado 2019.1 -> ../build/harness/harness.bit (+ .hwh, ps7_init.*, rpts)
    make simharness                 # harness testbench (discovery table, START, cache invalidate, mailbox, UART)
    xsct jtag_boot.tcl              # PL only: gios prompt on the Pmod UART (ttyUSB2), no ARM program
    cd baremetal && ./run.sh autograde   # ARM console (PS UART0, ttyUSB1) + staged progress checks
    hwtest/ab_18.py                 # FPS/perf A/B against 16's logs

## Harness (rtl/harness.v, 0x4000_0000-0x4000_FFFF on GP0)
- Bus: GP0 (FCLK1, 50 MHz, the MIPS clock) -> smartconnect_2 (AXI3 -> AXI4-Lite) -> sys_core. GP0
  and the MIPS share FCLK1, so there is no CDC inside the harness. The slave always answers
  (OKAY). Unmapped addresses read 0 and ignore writes.
- Header at 0x0 (MAGIC "HRNS" 0x48524E53, SHELL_ID 0x18000001, 6 features, 16-byte descriptors at
  0x40), then one 4 KiB window per feature:
  1 RESET 0x1000, 2 PERF 0x2000, 3 MAILBOX 0x3000, 4 MEMLOAD 0x4000, 5 CACHE 0x5000, 6 UART 0x6000.
  Types 7-15 are reserved for future "hypervisor" features: CPU debug (halt/step/regs), GPU pause,
  watchdog, IRQ.
- START (boot vector): StageF's reset PC comes from harness ENTRY. A START write holds the CPU in
  reset, gates the cache re/we ports, waits for both caches to go idle, then sweeps the I$ and D$
  tag RAM to invalid (256 clk). After that it releases the CPU at ENTRY. The ARM no longer types
  `jal` (no kick.py). A second path, `ustart`, injects `jal <entry>\r` into gios through the UART
  interposer.
- CACHE: auto-invalidate on every START (default on), plus an invalidate command with busy, done and
  a count.
- PERF: a second read port onto the 32 perf counters (ID 0x18FE0001), plus enable, freeze and clear.
- MAILBOX: 4 words each way, mapped to MIPS MMIO A2M 0x800000A0-AC (read) and M2A 0x800000B0-BC.
- UART interposer between the Pmod pins and the student UART, with RX and TX sniff FIFOs (16-bit
  microsecond timestamps, overflow flags) and an inject FIFO. Modes: pass (transparent, the reset
  default), inject-only (pin blocked), and merge at byte boundaries (sets a collision flag).
  TX suppress is optional.

## Console (baremetal/, HARNESS_HW=1 by default)
- Every run uses the same region, 0x10200000. Cache invalidate on START is what makes that safe.
  AUTO=0 is a control: with it, the stale-mailbox diagnostic fires.
- The progress checks are staged. Each check's MIPS image is XOR-masked with a key derived from the
  results of the previous checks (light obfuscation, `tools/mkstages.py`). The diagnostics never
  print expected values.
- Commands: `grade`/`progress`, `check N`, `start [addr]`, `ustart addr`, `cache [inv|auto 0|1]`,
  `perf [all]`, `uart [pass|inject|merge] [suppress] [nosniff]`, `inject TEXT`, `sniff`, `gios CMD`.

See STATUS.md for the results.
