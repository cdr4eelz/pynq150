# Proposed shell interfaces

This is a **proposal** for the frozen boundary between the course shell
and the student region. It is not, by itself, a decision record; see
[DECISIONS.md](DECISIONS.md) and [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md).
Signal names and addresses below are taken from the pynq150 RTL as it
stands in tests 13–16 (`RequestController.v`, `Cache.v`,
`rc_axi_fifo_adapter.v`, `perf_counters.v`, `sys_core.v`) and from the
CS150 memory map that vvizard documents. A prototype of the ARM-visible
control block now exists in `18_harness` (see [harness.md](harness.md)).
`course150-shell` is a staff-proposed repo name, not agreed
([OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#shell-repo-shape)).

The rule of thumb: students never instantiate a PS7, an AXI interconnect,
or an HDMI PHY, and they never write pin or timing constraints for the
board. They fill in modules whose ports are published and versioned.
Erik agreed to **foreshadow** later hypervisor-style control (MIPS,
UART, GPU) so the student-facing interface need not change lab by lab
([DECISIONS.md](DECISIONS.md), [ACTIONS.md](ACTIONS.md) A5). The exact
reserved slots (halt/step, register read, GPU pause) are still open
([OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#foreshadowed-hypervisor-slots)).

The ARM-side program that talks to this interface is the
[progress checker](progress_checker.md) (earlier called an autograder).
It has a student mode (staged, hinting) and a staff grading mode
(same suite, all stages, hidden tests, batch).

## Clock and reset

Today's system already uses three clocks, all generated in the shell:

| Clock | Rate | What runs on it |
|---|---|---|
| FCLK1 (`clk`) | 50 MHz | MIPS150, caches, RequestController, GPU, UART, perf counters, adapter command side, harness |
| FCLK0 (`axi_clk`) | 100 MHz | Adapter AXI side, SmartConnect, HP0 / HP2 |
| `pix_clk` | 40.000 MHz | 800×600@60 HDMI, PixelFeeder pixel side |

`jtag_boot.tcl` programs those rates in `ps7_init` (expected
`FPGA0_CLK_CTRL = 0x00200500`, `FPGA1_CLK_CTRL = 0x00400500`), then
releases the fabric resets in `ps7_post_config`.

Reset is already staged in `sys_core.v`: an external reset (button or
FCLK reset) is held until the adapter FIFOs report `ready`, and only then
is the RequestController and its clients released. A
checker-controlled **student-region reset** would reuse that staging and
would not re-train DDR or reload the bitstream between checks. The
PixelFeeder, HDMI, adapter, mailbox, harness, and counter block would
stay up, or would have their own clear-and-enable as they do today. The
`18_harness` RESET feature is the prototype: it holds only the MIPS,
drains in-flight cache traffic, and can invalidate the caches before
release. A plain reset does not clear `Cache.v` tags, which is why a
reused address in `17_baremetal` read the previous run's data.

Proposal: the student top has `clk`, `rst` (synchronous deassert, 50 MHz
domain only), and no AXI or pixel clocks. Cross-domain work stays in the
shell. Reserved, currently unused, student-facing pins or MMIO bits for
halt, step, and a debug-register probe can be documented now and left
tied off until a later shell implements them.

## Memory request / RequestController interface

The RequestController is the existing arbitration point. Each client
already has a typed port. Those ports are the natural frozen interface,
whether the RequestController itself is course-owned or a later lab.

Shared FIFO-style signals toward the memory adapter (MIG-style, as used
by `rc_axi_fifo_adapter`):

- Command: `caf_wren`, `caf_cadr[33:0]`, with `caf_full` and `caf_backlog`
  (the latter is `mig_caf` `prog_full`, used since test 12 so a PixelFeeder
  request still finds room).
- Write data: `wdf_wren`, `wdf_mdat[143:0]`, `wdf_full`.
- Read data: `rdf_wren`, `rdf_data[127:0]`, `rdf_rden`.

Per-client ports on the RequestController, unchanged from the cs150
sources used in pynq150:

| Client | Direction | Handshake |
|---|---|---|
| `inst_*` | I-cache, read/write/stall | `caf_wren/cadr`, `wdf_wren/mdat`, `rdf_rden`, `stall` in; `caf_full`, `wdf_full`, `rdf_wren` out |
| `data_*` | D-cache, same shape | same |
| `gcmd_*` | GraphicsProcessor command fetch, read-only | `raf_wren/addr[30:0]`, `rdf_rden` in; `raf_full`, `rdf_wren` out |
| `pixf_*` | PixelFeeder, read-only | same shape as `gcmd_*`. In test 15 this traffic left the RequestController and went out HP2; whether students still see a `pixf_*` port depends on whether HP2 stays in the shell. |
| `fill_*` | FrameFiller, write-only | `waf_wren/addr`, `wdf_wren/mdat` in; `waf_full`, `wdf_full` out |
| `line_*` | LineEngine, write-only | same |
| `bpas_*` | Bypass / ScanLineRunner, write-only | same |

A cache lab can be frozen one level up, at the `Cache.v` CPU-side ports
(`addr`, `din`, `we[3:0]`, `re`, `stall`, `dout`) plus the same CAF/WDF/RDF
memory handshake, so students do not have to speak RequestController
arbitration on day one.

The adapter in tests 06–15 is a 64-bit AXI4 master with up to 8 writes and
8 reads in flight and 4-beat (32-byte) INCR bursts. Test 16 can merge
consecutive 32-byte GPU writes into bursts of up to 128 bytes. Those
numbers are shell parameters (`MAX_WR_OUT`, `MAX_RD_OUT`, both capped at
15, and HP0's own outstanding limit is already 8). Students should not
have to change them for the default labs.

## MMIO, as the MIPS already sees it

The hardware decodes `ADDR[31:28]` only. The map vvizard documents, and
that GIOS / proj7 already use, should stay stable so staff test programs
and student programs written in the emulator run unchanged on the board:

| Nibble | Device | Canonical base |
|---|---|---|
| 0x1, 0x2, 0x3 | DDR (D$, I$, or both) | 0x10000000, 256 MiB. Frames at `BASE + N<<22` |
| 0x4 | BIOS ROM | 0x40000000, 16 KiB |
| 0x5 | D-scratch / shared memory | 0x50000000, 16 KiB |
| 0x6 | I-scratch | 0x60000000, 16 KiB |
| 0x8 | MemMapIO | 0x80000000, 16 KiB, repeats every 0x4000 |
| 0xC | ISR BRAM, `PC_ISR = 0xC0000180` | 0xC0000000, 16 KiB |

Registers used by software and by the current perf block:

| Address | Register | Notes |
|---|---|---|
| 0x80000008 | UART TX_DATA | existing |
| 0x80000058 | GP_CODE | a write starts the GPU command list |
| 0x80000080 | PRNG | existing |
| 0x80000084 | HaltVal | store-then-load; proj7 `q` / `HALT(v)` writes this and jumps to GIOS. Perf counters can freeze on this write. |
| 0x80000088–0x9C | extended area | still unused in the 18 prototype; reserved |
| 0x800000A0–AC | mailbox A2M, in `18_harness` | ARM writes, MIPS reads |
| 0x800000B0–BC | mailbox M2A, in `18_harness` | MIPS writes, ARM reads |
| 0x800000C0 | PERF_CTRL | bit 0 clear (pulse), bit 1 enable, bit 2 freeze-on-halt |
| 0x800000C4 | PERF_SEL | counter index 0..31 |
| 0x800000C8 | PERF_DATA | `counter[PERF_SEL]`; lags a SEL write by 3 clocks |

The CPU-visible MMIO block stays in the 50 MHz domain, decoded by
MemMapIO as now. The ARM should not be required to issue MIPS loads to
read counters or a mailbox.

## Perf counter block

`rtl/perf_counters.v` (first added in test 13, ID `0x13FE0001`; test 18
uses `0x18FE0001`) already counts the events a progress checker can
report as feedback: GPU busy, GPU write requests and accepts, stalls
broken down by PixelFeeder / CPU+GP / gate, accepted CPU and PixelFeeder
traffic, RequestController backlog and adapter full, AXI command counts,
outstanding-command sums (latency = sum / count), software frames,
vsyncs, missed vsyncs, and per-frame GPU busy. Test 15 added PixelFeeder
HP2 request/beat and underflow events.

Proposal: this block is course-owned and sits in the shell. Student RTL
does not instantiate it. The shell feeds it from the RequestController
and adapter probes that already exist, and it is visible in two places:

- to the MIPS, at `0x800000C0–C8`, so GIOS and staff programs can dump
  counters the way `perf_bench.py` does today;
- to the ARM, as a mirror on the harness PERF feature, so the progress
  checker does not have to go through the student CPU.

Freeze-on-halt should stay: a HaltVal write clears enable, so a run's
window ends when the program quits, and the checker can read a stable
set of counters afterwards.

## Mailbox and ARM control block

The shipping form of this block is the harness on `M_AXI_GP0`, described
in [harness.md](harness.md). A small AXI-lite slave, entirely in the
shell, gives the progress checker a side channel that a hung student CPU
cannot block, provided the interconnect in front of it has a timeout (the
18 prototype answers every access itself).

A starting set of registers, all ARM-visible, some also aliased into the
MIPS MMIO map so student software can post a result:

| Word | Purpose |
|---|---|
| `MAGIC` / `ID` | shell / counter revision, so the checker can refuse a mismatched bitstream |
| `PL_STATUS` | student-region reset state, adapter `ready`, sticky AXI or HP errors, PixelFeeder underflow |
| `STU_RESET` / START / ENTRY | hold or release the student region, set the boot vector |
| `MAILBOX_CMD` | checker to student: check index, start bit |
| `MAILBOX_STATUS` | student or shell: running, done, fault, HaltVal snapshot |
| `MAILBOX_RESULT` | a compact pass/fail code or a checksum the test program posts; used in staged unlock, not shown as a gold value |
| `PERF_SEL` / `PERF_DATA` | ARM mirror of the counter block |
| `WATCHDOG` | optional; the firewall trips and records a timeout here |

DDR itself is the large mailbox: the checker writes a test image into a
known region (the JTAG loader in test 12 already does this, including
the cs150 16-byte word-order swap), releases reset, and later checksums
the framebuffer or a result buffer. The register mailbox is only for
control and a small result word.

Test 12's loader notes still apply: MIPS word `i` of each 16-byte group
sits at ARM offset `(3-i)*4` with the same value, and the MIPS caches
are not snooped, so images must land in lines the CPU has not cached, or
the caches must be invalidated as part of start/reset.

## Foreshadowed hypervisor control

The student top should not have to change when the shell later grows a
richer debug plane. A proposed reservation, not implemented in v1.0:

- Reserved bits or a reserved debug port on the MIPS for halt, single
  step, and architectural register access.
- A reserved pause / inspect hook on the GPU, so the checker can stop
  command processing without rewriting the GPU interface.
- The harness UART interposer (type 6, already in the 18 prototype) is
  the UART side of this: sniff, inject, and suppress, sitting between
  the pins and the student's UART.

The harness discovery table already holds types 7–15 as reserved. Those
ids, and reserved registers inside types 1–6, are the natural place to
put the ARM-visible side of the same features. Older checkers skip
unknown types. The student-facing ports stay frozen.

## What the student top does not see

- PS7, SmartConnect, HP0 / HP2, DDR controller registers, MIG-style
  address maps.
- HDMI pins, TMDS, the pixel MMCM, and (unless a later lab opens it)
  the PixelFeeder.
- Pin and timing XDC, pblocks, implementation strategies. Test 12 needed
  a CPU pblock and a timing-driven flow to close 50 MHz with margin;
  that stays a shell problem.
- The harness window (`0x4000_0000` in the 18 prototype).
- The progress-checker binary, locked test images, and gold checksums.
