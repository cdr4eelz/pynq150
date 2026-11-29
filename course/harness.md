# Fabric harness (ARM-visible, extensible)

**Status: v1.0 implemented in `../18_harness/` (`rtl/harness.v`, bitstream `build/harness`, perf ID
`0x18FE0001`).** The 15/16 bitstreams have no harness (`PCW_USE_M_AXI_GP0 = 0`); for those the bare-metal app
(`../17_baremetal/`, or `../18_harness/baremetal/` built with `HARNESS_HW=0`) serves the same feature types from
"legacy" backends (SLCR, the DDR mailbox, plain DDR writes).

The harness is how the ARM manipulates and monitors the fabric: hold/start the MIPS, invalidate its caches,
read counters, exchange a mailbox with the MIPS, sniff and inject the student's UART. It must be extensible as
the course progresses without breaking older checkers, older bitstreams, or student designs.

The ARM software that uses it is a **progress checker**, not a grader: it helps students make progress
through ordered, staged checks with diagnostic feedback (see "ARM software structure"). The harness is shell
side and releases on its own schedule; it can foreshadow features (reserved types below) that later shell
releases turn on, independent of the lab-by-lab skeleton releases.

What is decided vs still open is recorded in [DECISIONS.md](DECISIONS.md),
[ACTIONS.md](ACTIONS.md), and [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md), not
only in this file.

## Block

An AXI4-Lite slave on PS `M_AXI_GP0`, window `0x4000_0000`, 64 KiB (`GP0 -> smartconnect_2 (AXI3 -> AXI4-Lite)
-> BD port M_AXI_H -> sys_core -> harness`).

- **Clock: FCLK1 (50 MHz), the MIPS clock.** GP0's `M_AXI_GP0_ACLK` and the SmartConnect run on FCLK1, so the
  harness and everything it touches (CPU reset, cache tag RAMs, perf counters, MMIO mailbox, UART lines) are
  in one clock domain: no CDC inside the harness. The PS side of GP0 does its own clock crossing.
  `rst_1` (proc_sys_reset on FCLK1 / FCLK_RESET1_N) resets the SmartConnect.
- **Never hangs.** Every access is decoded by the harness itself and answered in 2 clocks with `OKAY`
  (no SLVERR/DECERR). Unmapped addresses (header past 0x1C, table past NFEAT, unused windows 0x7000..0xF000,
  unused registers inside a window) read 0 and ignore writes. No student logic sits on the bus path, so no
  timeout is needed.
- **Caveat:** the legacy whole-PL reset (`SLCR.FPGA_RST_CTRL`, FCLK_RESETn) also resets the SmartConnect and
  the harness. Do not access the window while it is asserted (a GP0 access then can stall the ARM). With the
  harness, use the RESET feature instead; it holds only the MIPS CPU.
- Harness state (mailbox, ENTRY, UART mode, AUTO) is reset by the PL reset (FCLK resets / BTN0), not by a
  harness CPU hold or START.

```
0x0000  header (fixed layout, never changes)
0x0040  feature descriptor table (DESC_SIZE bytes each)
0x1000  feature window 1 (4 KiB aligned) ... 0x6000 window 6
```

### Header (all 32-bit, read-only)

| Offset | Name | Meaning |
|---|---|---|
| 0x00 | MAGIC | `0x48524E53` ("HRNS"). Anything else: no harness, do not touch the window. |
| 0x04 | SHELL_ID | build id of the shell. `0x18000001` = 18_harness rev 1. For logs and the bitstream check. |
| 0x08 | VERSION | `major<<16 \| minor` of the *header and table layout* (not of features). |
| 0x0C | NFEAT | number of descriptors in the table |
| 0x10 | TABLE_OFF | byte offset of the first descriptor (0x40 today) |
| 0x14 | DESC_SIZE | bytes per descriptor (16 today) |
| 0x18 | WINDOW_SIZE | default feature window size (0x1000) |
| 0x1C..0x3C | reserved | read as 0 |

v1.0 values: MAGIC `0x48524E53`, SHELL_ID `0x18000001`, VERSION `0x00010000`, NFEAT 6, TABLE_OFF 0x40,
DESC_SIZE 16, WINDOW_SIZE 0x1000. Descriptor *k* (0-based) = { TYPE k+1, VERSION `0x00010000`,
BASE `(k+1)*0x1000`, SIZE 0x1000 }.

### Descriptor (16 bytes today)

| Word | Name | Meaning |
|---|---|---|
| 0 | TYPE | feature type id (below). Types are allocated once and never reused. |
| 1 | VERSION | `major<<16 \| minor` of this feature |
| 2 | BASE | byte offset from the harness base; aligned to the feature's size |
| 3 | SIZE | window size in bytes (power of two, at least 0x1000) |

A reader steps by `DESC_SIZE`, not by 16, so descriptors can grow (for example a name, a capability
mask, an IRQ number) without breaking old software.

## Compatibility rules

1. **Append only.** Existing descriptors are never moved, renumbered, or removed in a shell that claims
   the same header `major`. New features are added at the end of the table with new type ids.
2. **Unknown types are ignored.** A checker walks the table, binds the types it has drivers for, and
   skips the rest (it may list them). It never fails because the table is longer than expected.
3. **Feature versions are additive.** Within one `major`, a feature only gains registers (at higher
   offsets or in previously reserved space) and gains bits that read 0 in older versions. Behavior of an
   existing register never changes. A checker's driver binds when `major` matches and uses `minor` to
   decide whether optional registers exist. A different `major` means "I do not know this": ignore it.
4. **Reserved means zero.** Reserved registers read 0 and ignore writes, so a newer driver can probe.
5. **Each feature owns its window.** No feature reads or writes another's registers. A feature that needs
   state from another goes through the ARM.
6. **Required features** for a check: the checker names the type ids it needs; if one is missing it
   reports the missing id and stops (it does not guess).
7. **Never trust a window without the magic.** If the header magic is wrong the ARM must not touch the
   window at all. On a bitstream without GP0 (15/16) even reading the magic hangs the ARM, so the app knows
   from its build (`HARNESS_HW`) whether to look.
8. **No hung window.** The harness answers every access itself (above). A feature that ever has to wait
   on student logic must answer from a register and report "not ready" in a status bit, never by stalling
   the bus.

## Feature types

Type ids are frozen once published. Types 7..10 are reserved now so the "hypervisor" control the course is
heading to (the ARM halting, stepping and inspecting the student's MIPS, pausing the GPU, gating the UART)
has fixed ids from the start. They are not in the v1.0 table; a later shell release adds them at the end of
the table, and older checkers skip them (rule 2). UART gating already exists as type 6 (RX inject-only mode
blocks the pin, TX_SUPPRESS gates the student's output). CPU_DEBUG and GPU_CTRL will need matching
debug ports on the student module (halt request / halted, step, a register read port); those belong in the
frozen student interface from the first release even if the shell ties them off at first.

| Type | Name | Purpose |
|---|---|---|
| 1 | RESET | hold / start the MIPS CPU (boot vector), shell status |
| 2 | PERF | ARM read port on the perf counters (same counters as MMIO `0x800000C0..C8`) + control |
| 3 | MAILBOX | 4 ARM->MIPS and 4 MIPS->ARM words, MMIO on the MIPS side |
| 4 | MEMLOAD | description of the memory window the ARM loads directly (info only in v1.0) |
| 5 | CACHE | I$/D$ tag invalidate (sweep), busy/done, auto-invalidate on release/START |
| 6 | UART | interposer between the Pmod UART pins and the student UART: sniff both ways, inject, suppress |
| 7 | CPU_DEBUG | *reserved (hypervisor)*: halt / single-step / resume the MIPS, read PC and the register file, breakpoints |
| 8 | GPU_CTRL | *reserved (hypervisor)*: pause / resume the GPU between commands, single-command step, read GPU status |
| 9 | WATCHDOG | *reserved*: cycles-to-hold limit for a hung design, STATUS cause |
| 10 | IRQ | *reserved*: harness -> ARM interrupt (mailbox, watchdog, UART) instead of polling |
| 11..15 | reserved | held for the next labs |
| 16+ | open | later features (framebuffer checksum engine, trace capture, interrupt controller, ...) |

All registers 32-bit; offsets are from the feature's BASE. "w" = write effect, "r" = read value.

### 1 RESET (v1.0) @0x1000

| Off | Name | Notes |
|---|---|---|
| 0x00 | CTRL | bit0 HOLD. Write 1: hold the CPU in reset now (and gate the cache ports). Write 0: release; if CACHE.AUTO=1 the caches are invalidated first. r: the last HOLD written. |
| 0x04 | STATUS | r: bit0 CPU held (harness hold, or the power-on staging), bit1 HP0 adapter ready, bit2 BUSY (drain / sweep / pre-release in progress), bit3 sticky adapter AXI error, bit4 sticky PixelFeeder underflow, bit5 HP2 reader error, bits 8:6 FSM state (0 run, 1 hold, 2 drain, 3 sweep, 4 pre-release) |
| 0x08 | ENTRY | the CPU boot vector (reset PC); default `0x40000000` (gios BIOS). w: set it (only while idle) without starting. |
| 0x0C | START | w: ENTRY = value, then hold -> drain -> invalidate (if AUTO) -> release at ENTRY. r: number of STARTs. |

Sequence (`harness.v`): **hold** the CPU (its reset input) and block new cache requests; **drain**: wait until
both caches are idle (min 64, max 4096 clocks) so no refill is in flight; **sweep** 256 clocks writing zero to
every tag (valid bit off) in both caches; **pre-release**: one clock with the CPU still in reset and the cache
ports open, so the first instruction fetch at ENTRY is captured; **run**. A START from RUN goes through the
same sequence (it restarts the MIPS). START takes ~6 us (300-400 clocks at 50 MHz).

How the MIPS is started (why a boot vector): `MIPS150`'s reset PC was the constant `PC_BOOT = 0x40000000`.
18 makes it a port (`StageF.pc_boot`) driven by ENTRY. A START is then a CPU reset with a different reset PC:
it does not depend on gios being alive, on the UART, or on any software state in the MIPS; it works after a
hang; and the CPU starts with a clean pipeline. The alternative, typing `jal ADDR` into gios through the UART
feature, is kept as the `ustart` console command (it needs a live gios prompt, ~1 ms of serial time, and the
caller must invalidate the caches separately).

### 2 PERF (v1.0) @0x2000

| Off | Name | Notes |
|---|---|---|
| 0x00 | CTRL | w: bit0 clear (pulse), bit1 enable, bit2 freeze-on-halt, same bits and the same register as MMIO `0x800000C0` (the last writer wins). r: bit1 enable. |
| 0x04 | SEL | counter index 0..31 (independent of the MIPS's `0x800000C4`) |
| 0x08 | DATA | `counter[SEL]` (a second read port; valid on the next access after SEL) |
| 0x0C | NCOUNT | 32 |

Counter indices as in `16_wr_bursts` (28 = `AW_BURSTS`, 31 = ID). ID is `0x18FE0001` for the 18 bitstream.
A CPU reset (hold/START) resets the MMIO control to enable + freeze-on-halt, as before.

### 3 MAILBOX (v1.0) @0x3000

| Off | Name | MIPS side | Notes |
|---|---|---|---|
| 0x00..0x0C | A2M[0..3] | `lw 0x800000A0..AC` | ARM writes, MIPS reads |
| 0x10..0x1C | M2A[0..3] | `sw 0x800000B0..BC` (also readable) | MIPS writes, ARM reads; the ARM may also write (a MIPS write in the same clock wins) |
| 0x20 | CLEAR | | w: zero all 8 words |

Registers, not memory: uncached on the MIPS side, so no cache can make them stale; they survive CPU
hold/START. Bulk results (counter dumps, buffers) stay in DDR. Checker convention (18 console): A2M[0] = CMD,
A2M[1] = argument; M2A[0] = CMD seen, M2A[1] = STATUS (1 running, 2 done, written last), M2A[2] = RESULT,
M2A[3] = CHECK.

### 4 MEMLOAD (v1.0, info only) @0x4000

| Off | Name | v1.0 value |
|---|---|---|
| 0x00 | CPU_BASE | `0x10000000`: MIPS addresses of the DDR window |
| 0x04 | SIZE | `0x10000000` |
| 0x08 | ARM_PHYS | `0x10000000`: ARM physical address of CPU_BASE |
| 0x0C | FLAGS | bit0: words are swapped inside each 16-byte beat: CPU word at A is at ARM `(P & ~0xF) \| (0xC - (P & 0xC))`, P = ARM_PHYS + (A - CPU_BASE) |
| 0x10 | LINE_BYTES | 32 (cache line) |

The ARM writes DDR directly (much faster than single GP0 beats) and checks these values before it does.
After loading code or data the MIPS may have cached, the loader relies on CACHE (START does it). A later
minor version can add an ADDR/DATA port, a bulk/DMA mode and on-chip BRAM targets; a decrypting loader writes
through whichever path exists.

### 5 CACHE (v1.0) @0x5000

| Off | Name | Notes |
|---|---|---|
| 0x00 | CTRL | w bit0: invalidate both caches now. If the CPU is held it stays held; if it is running this is hold + invalidate + restart at ENTRY. |
| 0x04 | STATUS | bit0 busy, bit1 done (the last requested sweep finished), bits 31:16 number of sweeps since PL reset |
| 0x08 | LINES | 256 (lines per cache; 32 B lines, 8 KiB each) |
| 0x0C | AUTO | bit0, default 1: invalidate as part of every START and every CTRL.HOLD release |

Why: `Cache.v` resets only the tag RAM's output register, so a reset never cleared the caches; a test reusing
an address after a reset read the previous run's lines (found on the board with 17). The sweep drives tag
port A (`inv`, `inv_idx`) with priority over the cache's own tag writes; the RESET sequence guarantees none
are pending (drain) and none start (ports gated).

### 6 UART (v1.0) @0x6000: interposer

```
Pmod RX pin -> [sync] --+--------------------> mode mux --> student UART RX --> [RX sniffer] -> RX FIFO
                        |                         ^
                        +-> [pin deserializer]    |  (merge: line owner per frame)
ARM INJECT -> inject FIFO (64) -> serializer -----+
student UART TX -----------------------------> [TX sniffer] -> TX FIFO
                 \--> (TX_SUPPRESS ? idle : TX) -> [IOB] -> Pmod TX pin
```

| Off | Name | Notes |
|---|---|---|
| 0x00 | CTRL | bits1:0 RX_MODE: 0 pass-through, 1 inject only (pin blocked), 2 merge; bit2 TX_SUPPRESS (pin TX held idle, the sniffer still sees it); bit3 SNIFF_EN; w bit4: clear FIFOs and sticky flags (self-clearing). Default after reset `0x8`: transparent, sniffing. |
| 0x04 | STATUS | bit0 inject FIFO full, bit1 injecting (FIFO not empty or serializer busy), bit2 RX sniff not empty, bit3 TX sniff not empty, bit4 RX sniff overflow, bit5 TX sniff overflow, bit6 merge collision, bit7 inject overflow (sticky bits cleared by CTRL bit4) |
| 0x08 | INJECT | w: push a byte (bits 7:0) |
| 0x0C | RX_SNIFF | r (pops): `{valid[31], 0[30:24], t_us[23:8], byte[7:0]}`: bytes the student received |
| 0x10 | TX_SNIFF | r (pops): same format, bytes the student transmitted |
| 0x14 | BAUD_DIV | clocks per bit (`CPU_FREQ/115200` = 434 at 50 MHz) |
| 0x18 | COUNTS | `{tx_bytes[31:16], rx_bytes[15:0]}` since the last clear (wrapping) |
| 0x1C | TS_NOW | the free-running microsecond counter the timestamps use (16 bits) |

Design choice: **tap the serial line, deserialize only to sniff.** In pass-through the student RX is a wire
from the synchronized pin (the same 2-flop path as before), so timing, glitches and baud tolerance are exactly
what the student's receiver saw before; the sniffers are passive deserializers at the design baud (115200,
8N1; framing not checked). Injection is reserialized at the design baud by the harness. In merge mode the
injector only takes the line between pin frames (pin idle and its deserializer idle) and keeps it for a whole
frame; a pin start bit during an injected frame sets the collision flag (that pin byte is lost). Re-timing
everything through a deserialize/reserialize path was rejected: it would add a frame of latency and hide the
student's own baud/framing bugs. The FIFOs are 256 entries per sniff direction and 64 for injection.

## ARM software structure

`18_harness/baremetal/arm/main.c` (from `17_baremetal`) is organized as:

```
harness_enumerate()      read the header and table (or build the virtual table without RTL)
driver_table[]           { type, name, major, ops }, one row per feature TYPE the console knows
find_driver(feature)     bind by type and major; unknown -> "no driver, ignored"
feat_ops(type)           the shell/checker get a driver's typed ops only through this
h_reset / h_start / h_perf_snapshot / h_mbox_* / h_mem_* / h_cache / h_uart   thin wrappers
```

Adding a feature means adding its ops struct, one `driver_table[]` row, and (optionally) a console
command. The shell, the loader and the check table do not change. The `harness` console command prints
the table, the bound driver, and any ignored entries.

Two backends per driver:

- `leg_*` (`HARNESS_HW=0`, and 17): works on the 15/16 bitstreams. SLCR for RESET, the MIPS-posted DDR block
  for PERF and MAILBOX, direct DDR writes for MEMLOAD. Needs the host `jal` kick and a fresh region per run.
- `hw_*` (`HARNESS_HW=1`, the 18 default): the register maps above, tested on the board with the 18 bitstream.
  The checker STARTs every check at the same address (`0x10200000`); no kick.py.

Checks are **ordered and staged** (`18_harness/baremetal`): check *n*'s MIPS image is stored lightly
obfuscated (XOR keystream, `tools/mkstages.py`) under key *k[n]*, and *k[n+1]* is derived from the RESULT and
CHECK words the design under test posts when check *n* passes (a fixed token for the watchdog check). A design
that has not passed check *n* cannot load check *n+1*; `progress` runs the checks in order and stops at the
first that does not pass. Output is diagnostic (what failed and where to look: stale cache, store path, first
bad buffer word), never the expected values. This is deliberately not cryptographic; it only makes jumping
ahead useless, and academic-conduct rules cover the rest.

The legacy table is a *virtual* table of the same shape, so the console prints the same listing either way.

## Student-facing consequences

- Students never see the harness window; it is shell-side. A student module gets `clk`, `rst`, and its
  published ports only (see [shell_interface.md](shell_interface.md)).
- A new shell revision may add features; a checker built for revision N still runs on revision N+k as long
  as the header `major` and the needed features' `major`s match. Thresholds are still published against
  a named shell revision (SHELL_ID).
- The checker prints `SHELL_ID`, the header version and the feature list at the top of every run, so a
  mismatched bitstream is visible in the log.

## Open questions

- Does the memory loader get its own AXI port for speed (the HP ports are already used by the memory adapter
  and the display), or is direct DDR + CACHE enough?
- A watchdog in RESET (cycles before the harness forces a hold), so a hung student design is caught without the
  ARM polling.
- Is `STATUS` sticky-clear by write-1 enough, or do we want an event FIFO?
- Who owns type-id allocation (a table in this folder, edited by staff only)?
- Interrupts: add a type for an interrupt controller, or keep the ARM polling for the labs?

## Course repo layout, progress-checker modes, and foreshadowed hypervisor features

This section was added after later clarifications. It does not change the
v1.0 register map above.

That the shell/harness line stays separate from per-lab skeleton
releases is decided ([DECISIONS.md](DECISIONS.md), [ACTIONS.md](ACTIONS.md)
A6). A staff-owned `course150-shell` repo, independently versioned, is
a **proposal**, not agreed
([OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#shell-repo-shape)). Under that
proposal, `pynq150` stays the staff R&D bench and the skeleton pins a
tagged shell release. The exact reserved hypervisor slots are also
still open
([OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#foreshadowed-hypervisor-slots)).

The ARM-side program was earlier called an autograder. It is a
**progress checker**: in student mode it steps along with the student,
with hints and staged unlock, at milestone granularity. The same on-board
test suite also has a staff grading mode (all stages, hidden tests, full
detail, batch over submissions) for TAs and the instructor. Students are
expected to write their own Verilog testbenches; the checker does not
replace that work. The modes and the other staff layers (testbenches,
software tests, vvizard simulation) are in
[progress_checker.md](progress_checker.md).

**Foreshadow, implement later.** Types 7–15 are already reserved. The
proposal is to treat some of those reserved ids, and reserved
bits or registers inside existing features, as a future
hypervisor-style control plane over the student MIPS, UART, and GPU
(for example: halt and single-step the CPU, read architectural
registers, pause or inspect the GPU, richer UART gating). The
discovery table and the student-facing ports stay frozen; a later
shell release can fill those slots in. Older checkers skip unknown
types, as the compatibility rules already require. v1.0 only
implements types 1–6.

## Submission pickup and grading modes (clarification)

Added after a later clarification. It does not change the v1.0 map
or the reserved hypervisor slots above.

Student mode of the checker is **pre-grading**: the student runs
basic, unlocked checks on their own board before they submit. Official
submission is a git tag in the skeleton repo. A CI-like process picks
up the most recent qualifying tag at or before the due date (the
instructor can override) and may run a resource-intensive staff-mode
check (build into the shell, simulation, and — as unconfirmed
proposals — hidden tests or a board farm; see
[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#staff-proposals-erik-has-not-confirmed)). That snapshot is also subjected to AI review and human
examination as needed, and the student discusses the code with a TA
in a brief interview. Details are in
[progress_checker.md](progress_checker.md#submission-and-grading-flow).
The harness itself only has to support the two on-board modes
(student and staff) plus a reliable `SHELL_ID` in the report;
tag pickup and interviews live outside the fabric.
