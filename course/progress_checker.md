# Progress checker (detail)

This document is the detailed design of the Zynq ARM-side program that
helps students make progress on the PL labs. It was earlier called an
autograder.

**What is decided, and what is not.** Design Erik has stated is in
[DECISIONS.md](DECISIONS.md) (learning-first checker, milestone
prompts, two grading modes, git-tag submission, rate-limited
autograder queue, free baseline tools, and so on). Development
actions are in [ACTIONS.md](ACTIONS.md). Mechanisms in *this* file
that he has not confirmed — staged-unlock key derivation, tag
naming, a board farm, hidden tests, self-paced / edX packaging,
`course150-shell` as a repo name — are **staff proposals**. They
are collected in [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md) and must
not be read as course policy.

The flow is written against what pynq150 already does from the host
(JTAG boot, `jtag_load.tcl`, `perf_bench.py`, scene checksums, HDMI
capture), the measurement work in tests 13–16, the bare-metal console in
`17_baremetal`, and the harness prototype in `18_harness`.

## What it is for

The checker walks a student through a sequence of staff-written tests
at milestone granularity, reports what failed and how, and can prompt
or hint so they can fix their Verilog and move on. It does not assist
with every minute step: students are expected to write their own
Verilog testbenches and to debug at that grain themselves. It should
be virtually useless as a way to jump ahead to a later solution:
later checks only become useful after earlier tests pass.

Erik required that later checks only become useful after earlier
ones pass, and that obfuscation only make abuse inconvenient, not
be cryptographically secure. A **staff proposal** (not confirmed;
see [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#staff-proposals-erik-has-not-confirmed))
is **staged unlock** by encrypting each next image with a key
derived from results of passing the prior checks, for example a
hash of signatures or checksums the student's hardware produced.
A student who skips ahead would then get an image they cannot
decrypt. Academic conduct rules cover the rest.

Feedback is diagnostic: which instruction, cache case, or GPU command
failed, and how (wrong value, timeout, underflow, hung AXI). It does
not reveal the expected answer, a gold framebuffer, or any reference
RTL. Performance counters (frame time, GPU busy, stalls, missed vsyncs)
are printed as feedback so a student can see whether a change helped.
They are not points and they do not gate later checks unless a
functional test depends on them (for example, a scene that must finish
without hanging).

The on-board checker always uses the shared staff test images.
Students can write programs, including with vvizard, to explore.
Those programs never unlock the next official check.

## Stepping, hints, and milestone granularity

The checker should step along with the student. After a failed
milestone it can prompt or hint: which area to look at, which
milestone is incomplete, or a question that points at the bug class
(for example, that a store did not update a word, or that a cache
line looks stale) without handing over the fix, the expected value,
or any reference RTL.

Those checks sit at milestone granularity: a cache that hits and
misses correctly, a CPU that passes a named ISA group, a GPU that
draws a staff command list. Getting from a blank module to a passing
milestone is the student's work, including the Verilog testbenches
they write for themselves. The checker is not a substitute for that
day-to-day simulation and debug.

## Student mode and staff grading mode

The on-board checks are one shared test suite. Erik's two grading
modes map onto that suite as follows. A check a student already ran
in pre-grading is the same check staff will run after submission;
what changes is unlock policy, which tests are visible, how much is
printed, and whether the run is interactive or batched.

- **Pre-grading (student mode)** is the default on a student's board,
  before they submit. It is how they try to get the work to pass the
  basic, unlocked checks. Hints and diagnostics are on. Later images
  stay locked until earlier ones pass. Hidden tests used only after
  submission are not run, or are not distinguishable as such. The
  session is meant to help the student reach the next milestone. A
  passing pre-grade is encouragement to submit, not the official
  result.
- **Post-submission / staff grading mode** is what the CI-like
  process, TAs, and the instructor use on a tagged submission. The
  same suite is available in full, including hidden tests, with full
  detail (values student mode withholds) and no hints. It can be
  scripted as a batch, and it may include resource-intensive steps
  (a clean build into the shell, staff testbenches, vvizard
  simulation, an on-board run) that a student is not expected to
  wait through locally.

The submission path, due-date rule, review layers, and TA interview
are in [Submission and grading flow](#submission-and-grading-flow)
below.

## Student-authored testbenches and staff test-suite layers

Student-authored Verilog testbenches are expected, and may be reviewed
or graded as part of the lab, separately from the on-board checker.
The skeleton can ship a stub bench or a simulation harness; filling it
in and adding cases is student work.

Staff also keep tests that are not the on-board checker, in several
layers:

| Layer | What it is | Who runs it | Notes |
|---|---|---|---|
| Student Verilog testbenches | Benches the student writes against their modules | The student, in simulation | Expected; possibly reviewed or graded |
| Staff Verilog testbenches | Course-owned benches against the frozen interfaces | Staff; perhaps offered to students as optional local sim without gold results | Finer-grained RTL checks than the on-board milestones |
| Staff code / software tests | MIPS or host programs that exercise the ISA, caches, GPU commands, GIOS | Staff, and the on-board suite in either mode | The shared images live here |
| vvizard simulation | The same staff programs, and student-written software, on the host emulator | Students and staff | Lets students write and debug software without MIPS or C blocking FPGA work; staff can run the software layer of the suite here too. vvizard does not model cache, stall, or GPU-busy timing, so it is not a substitute for on-board checks or performance feedback. |
| On-board progress checker | The shared suite, in student (pre-grading) or staff (post-submission) mode, on the PYNQ | Students locally before submit; CI and TAs after a git tag | Milestone granularity, harness, framebuffer checksums, counters |

## Submission and grading flow

This is a proposal for how work goes from a student's board to a
recorded result. It is separate from the day-to-day progress
checker, but it uses the same suite.

**Pre-grading.** The student builds against the pinned shell, runs
their own Verilog testbenches, and runs student mode of the on-board
checker until the basic milestones pass. That run stays on their
machine. It is not a submission.

**Submission via git.** When they are ready, they tag a commit in
their skeleton repo (a course-assigned repo or a fork; the exact
hosting is open). A CI-like process watches for those tags and
starts a check that can be resource-intensive: stitch the student
RTL into the locked shell, run staff Verilog testbenches, software
tests, and vvizard simulation, and, if a board farm exists
(a **staff proposal**, not confirmed; see
[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#staff-proposals-erik-has-not-confirmed)),
run staff grading mode of the on-board suite. Students can tag more
than once.

A proposed tag convention, **not decided**:

- One tag per attempt, annotated: `submit/lab<NN>/<k>`, for example
  `submit/lab03/1`, `submit/lab03/2`.
- A moving convenience tag `submit/lab<NN>` may point at the attempt
  the student currently means, but the official record is the
  attempt tags, so earlier attempts are not lost if the name is
  moved.
- Tags that do not match `submit/lab<NN>` or `submit/lab<NN>/<k>`
  are ignored by the pickup.

**Due-date selection.** The official submission for a lab is the
most recent qualifying tag whose submission time is at or before
the due date. "Most recent" is a proposal to use the annotated-tag
time (when they pushed the attempt), not the commit date, so an
old commit tagged just before the deadline still counts as a
new submission of that snapshot. A tag created after the due date
does not count, even if the commit is older. The instructor can
intervene: grant an extension, accept a later tag, or designate a
different commit. Without that intervention, the rule above stands.

**CI pipeline stages** (proposal, in order). The service around
these stages is a classic autograder: rate limits, a queue, and
worker pools, described in
[Autograder service and toolchain](#autograder-service-and-toolchain).

1. A tag push matching the convention triggers pickup, or a periodic
   scan finds new tags. Rate limits and queue policy are applied here.
2. Checkout that exact commit of the student repo, and record the
   tag name, tagger time, and pin of `course150-shell`.
3. Build the student RTL into the locked shell. This is the
   expensive Vivado step. A build failure is a failed automatic
   check, reported as such.
4. Run the staff layers that do not need a board: Verilog
   testbenches, software / code tests, vvizard simulation.
5. Optionally program a staff board (or a farm) and run staff
   grading mode of the on-board suite, including hidden tests.
6. Write a machine-readable report and artifacts (logs, bitstream
   hash, `SHELL_ID`, counter snapshots).
7. Queue AI review of the submitted code and of the automatic
   report.
8. Flag the submission for human examination when the automatic
   or AI pass says so, or by staff policy (for example a random
   sample, a first offense, or a failed interview later).

**Review layers.** A submission is subjected to automatic checks,
AI review, and human examination as necessary. Automatic checks
are the source of pass/fail on the functional suite. AI review is
a staff aid (code quality, possible misconduct, odd structure); it
is not, in this proposal, a grade by itself. Human examination
covers what the other two cannot or should not decide.

**TA interview.** For most labs, a functional submission is
sufficient on the automatic side: the required milestones pass,
and there is no separate performance grade. The student is still
required to discuss the code with a TA in a brief interview. The
interview is part of the lab, not an optional extra. What is asked,
how long it runs, and how it is scheduled are open; the intent is
a short conversation that shows the student can explain what they
submitted.

**Reconciliation with the checker modes.** Pre-grading is student
mode, run by the student, with hints and staged unlock. The
post-submission CI run is staff grading mode, without hints, with
hidden tests, in batch. The interview and the AI/human review are
not modes of the on-board checker; they are layers on top of a
tagged submission. A self-paced or edX offering may stop at
pre-grading, or may offer an optional hosted autograder, without a
TA interview; see below.

## Autograder service and toolchain

The post-submission CI check is a classic autograder service, of
the kind Erik has helped build in earlier academic work. It is more
than a git hook that runs a script: it has to stay fair and alive
when a lab is due and many students tag at once.

**Service shape** (proposal):

- **Rate limits** per student, so a tight loop of tags cannot
  monopolize workers (for example a limit on official scoring runs
  per lab per hour, with a longer queue or a reject-and-retry for
  extras). Pre-grading on the student's own board is not rate
  limited by this service.
- **A submission queue** that holds accepted tags until a worker
  is free, with visible position or estimated wait.
- **Worker pools** with separate slots, or at least separate
  queues, for: simulation (Icarus, Verilator, xsim), Vivado builds,
  and an optional board farm. A hung sim should not block a board.
- **Timeouts** on every stage, with a clear "timed out" result
  rather than a stuck job.
- **Fair scheduling near deadlines**, so a burst of last-minute
  tags is served fairly (for example per-student fairness or a
  cap on concurrent jobs from one student) instead of first-come
  first-served until the workers fall over.
- **Result reporting** back to the student: the automatic
  pass/fail, logs that do not leak hidden tests or gold values,
  the bitstream or `SHELL_ID` hash, and whether a board run was
  part of this job.

**Baseline toolchain: free tools only, so the course can travel.**
The required path must work with tools a home or edX student can
obtain without a paid EDA license. Licensing below was checked
against the projects' and AMD's public pages (November 2026); it
is not legal advice, and edition names have changed over time.

- **Icarus Verilog** (`iverilog` / `vvp`) is open source under
  the GNU GPL v2 (https://github.com/steveicarus/iverilog). It
  aims at IEEE 1364 Verilog and a slowly growing SystemVerilog
  subset, not the entire IEEE 1800 language.
- **Verilator** is open source under the GNU LGPL v3 or the Perl
  Artistic License 2.0 (https://verilator.org). It compiles a
  synthesizable SystemVerilog subset to C++. It is not an
  event-driven drop-in for every testbench that runs on Icarus or
  xsim, which is one reason the required suite has to stay in the
  intersection of the three.
- **AMD Vivado Simulator** is the simulator bundled with Vivado.
  The command-line tools are `xvlog` / `xvhdl`, `xelab`, and
  `xsim`. AMD's documentation also calls this target `XSim`. It
  is included with Vivado at no additional cost. It should not be
  confused with **ISim**, the ISE Design Suite simulator that
  Vivado replaced (UG910).
- **Vivado itself is proprietary** (AMD EULA), not open source,
  even when it is free of charge. For the PYNQ-Z2 device
  (`xc7z020`, Zynq-7000), a no-cost edition is enough:
  - Through **2025.2**, that edition is **Vivado ML Standard**
    (the successor of Vivado HL WebPACK). AMD's licensing FAQ
    says Standard does not require a Flex license file.
    `xc7z020` is in that device list.
  - From **2026.1**, AMD moved to a tiered model. The **Basic**
    tier is listed at $0 with a free annual license file from the
    AMD Product Licensing site (UG973, June 2026; AMD Vivado
    licensing options). AMD's options page lists 7 Series,
    including Zynq-7000, under Basic. Without a valid license
    file, 2026.1 and later will not launch.

The current pynq150 staff tree uses Vivado 2019.1. Which version
the course pins is still open; the requirement is only that the
pinned version's no-cost tier still targets `xc7z020`.

**Optional, never required:** institution-hosted proprietary
simulators such as Synopsys VCS, and the other third-party
simulators Vivado can target (Questa, Xcelium, and so on), may
be used where a license server already exists. They must not be
the only way to run a required test. A CI matrix can run them as
extra columns.

**Simulator-portable tests.** Staff Verilog testbenches, student
bench templates, and any CI sim of the student RTL should stick
to a subset that Icarus, Verilator, and xsim all accept. A
practical default, until a language policy is decided, is
Verilog-2005, plus only those SystemVerilog constructs that the
CI matrix has shown work on all three. Avoid timing-delay tricks
and unsynthesizable benches that Verilator will not run, and
avoid Icarus-only or xsim-only system tasks. The autograder
should run the required sim jobs on at least Icarus and
Verilator, and on xsim when Vivado is already being invoked for
a build. A failure on any required simulator is a failed
automatic check.

Whether the intro course should teach SystemVerilog at all, and
a staff proposal to start with Verilog-2005 and later add a
synthesizable SV subset (still required to pass all three
simulators), is an open question:
[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#introducing-systemverilog-in-an-intro-course).

**Self-paced and edX** (a goal Erik called ideal, **not a
decision** to ship an edX course; see
[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#edx-or-self-paced-home-use)).
A staff sketch of that mode, with a PYNQ-Z2 and the free tools
above:

- The local progress checker and the student's own testbenches
  are the main path. There is no required CI, and no TA
  interview.
- A hosted autograder, if someone runs one, is optional: same
  suite and toolchain, probably with tighter rate limits and
  without a board farm unless a host provides one.
- Hidden tests and gold values still have to stay off the
  student image, or the staged-unlock obfuscation is the only
  protection, which is already described as inconvenient rather
  than secure.
- Materials and scripts must not assume a campus license
  server, a particular Linux distro beyond what Vivado and the
  open-source tools document, or a staff member at a console.

Campus offerings can still add the full autograder, the board
farm, AI and human review, and the TA interview on top of that
baseline.

## Roles of the two cores

- **Core 0** runs the progress checker. It loads the next unlocked test
  image into DDR, resets and releases the student region, waits for a
  mailbox done / HaltVal / watchdog, reads the perf counters, checksums
  DDR, prints diagnostic feedback, and, on a pass, derives the key
  material that unlocks the next image.
- **Core 1**, optionally, hosts a GIOS-style console so a student can
  poke the system the way we do today over the Pmod UART. It must not be
  able to decrypt locked images or rewrite the check sequence. If core 1
  is left idle, GIOS can stay on the MIPS and talk UART as it does in
  tests 11–15; the harness UART tap is another way for the ARM to type
  commands and read replies without a second core.

Whether the shipping checker is bare-metal or a small Linux image is
still open. The first prototype (`17_baremetal`, then `18_harness`) is
bare-metal, loaded over JTAG. The JTAG path used from test 10 onward
ran no ARM program at all. A Linux-overlay load of test 10 failed every
cache and hazard read, most likely because the PYNQ software applied
FCLK rates only after the bitstream went in. A course SD-card image
would need to set clocks and hold the fabric in reset until `ps7_init`
and `ps7_post_config` (or the equivalent) have finished, the way
`jtag_boot.tcl` already does.

## Checker flow

A single check, in order:

1. Hold the student region in reset. Leave DDR, the adapter, HDMI, the
   harness, and the mailbox up if the bitstream is already loaded.
2. Clear the perf counters and the mailbox. Clear sticky error bits.
   Invalidate the MIPS caches (a plain reset does not; see the CACHE
   feature in [harness.md](harness.md)).
3. Derive the key for this check from the signatures of the checks
   already passed, or use the first-check key. Decrypt the staff test
   image in ARM memory, verify a simple integrity tag, and write it
   into DDR (and BIOS / I-scratch / D-scratch / ISR BRAM if that test
   needs them). Use the known 16-byte word-order swap so the MIPS and
   the ARM agree on contents. Zero the ARM plaintext buffer afterwards.
4. Release the student-region reset and start the MIPS at the agreed
   entry (the harness START register in `18_harness` does this without
   typing `jal` on the Pmod UART).
5. Wait until one of: mailbox `done`, a HaltVal write (proj7's `q` and
   `HALT(v)` already do this, and freeze-on-halt stops the counters),
   a firewall timeout, or a wall-time limit.
6. Read `MAILBOX_RESULT`, HaltVal, sticky errors, and the counter block.
7. Checksum the agreed framebuffer or data region in DDR. Do not require
   an HDMI capture for a pass, and do not print the gold checksum or
   gold pixels. Capture can remain a staff debug tool, as it was for
   tests 11–15 (test 14 already showed that a per-row XOR of the
   800×600 framebuffer is enough to compare two GPU builds).
8. If the check passed, record the signature that will feed the next
   key, and print a short diagnostic that it passed. If it failed,
   print what failed and how, then leave the next image locked. Reset
   the student region before the next attempt, so a hung AXI
   transaction or a dirty cache cannot leak.

A full session prints a progress report on the ARM UART and, if the
board is on a network and the course chooses to collect it, can post
the same text to a server. Central collection is optional.

## Check types

**Functional checks**, reported as pass or fail with a diagnostic:

- An ISA suite and small memory tests, in the spirit of the icache and
  dcache stages already run over GIOS in tests 11–12. On a failure, name
  the instruction or addressing case and the observed behaviour (illegal
  result, trap, hang), not the expected register value.
- Cache behaviour: hits, misses, write-through, and the cases that
  today's `simhz` benches cover (same-line races at the adapter belong
  to the shell if the adapter is course-owned).
- GPU correctness: fixed command lists (fills, lines, ellipses,
  rectangles). Compare against a gold framebuffer checksum that the
  checker keeps to itself. Test 14's `scene_check.py` compared 13 and
  14 this way with 600 row XOR checksums. The student is told which
  command or region differed, not what the pixels should have been.
- HDMI correctness is implied by a stable framebuffer and by the
  PixelFeeder underflow counter staying at zero. A capture card is not
  part of the student-facing check.

**Performance feedback** (not a score, and not a gate unless the design
hung):

- Frame time and missed vsyncs, from counters 19–25, on a staff scene.
  proj7 with the sweeper on is the scene that first showed the 60 FPS
  cliff. The stress app used with test 15 (load levels 0–9, optional
  CPU traffic, started from D-scratch with `file 50000000` and
  `jal 50000000`) is a better workout once 60 FPS is cheap: in test 15,
  levels 6 and 9 sat at 31 and 21 FPS even after the HP2 split; test 16
  later raised level 9 to 31 FPS with longer write bursts.
- GPU busy time per frame, GPU writes per frame, and request-cycle
  stalls (PixelFeeder, CPU, gate).
- Memory-side counters: backlog, adapter full, write/read latency from
  the outstanding sums, accepted AXI commands.

These numbers are only comparable against a named shell revision
(`SHELL_ID`). If the address map, HP port split, or adapter burst
length later change, the commentary around "looks healthy" changes
with them; there is no grade scale to republish.

## Safety

A student design will hang. The ARM has to survive that.

- **AXI timeout / firewall** on every master that comes out of the
  student region (and on the path from the student CPU toward the
  mailbox, if that alias exists). A transaction that does not complete
  is aborted, an error bit is set, and the checker resets the student
  region. The ARM's own path to the harness, the counter mirror, and
  DDR must not share that hazard without a timeout of its own. The
  `18_harness` block answers every GP0 access itself, which is the
  prototype for the harness window.
- **Student-region reset** between checks, without reloading the
  bitstream or re-training DDR, including a cache invalidate.
- **Wall-time limits** on every wait, in addition to the firewall.
- **No student access** to PS control registers, to the HP port
  configuration, or to locked test images and gold checksums in the
  clear.
- **Outstanding-command caps** already present in the adapter stay in
  the shell so a student module cannot issue an unbounded number of
  in-flight AXI bursts.

## Delivery

Students work in the semester skeleton, which would pin a locked
shell release (`course150-shell` is a **staff-proposed** repo
name, not decided; see
[OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#shell-repo-shape) and
[DECISIONS.md](DECISIONS.md)). They build their Verilog against that shell
and run pre-grading (student mode) themselves. Official submission
is a git tag, picked up as described in
[Submission and grading flow](#submission-and-grading-flow). SD-card
boot is the intended student path for pre-grading and has not been
tried yet. Staff development can keep using JTAG boot, as pynq150
does: boot jumper on JTAG, `xsct jtag_boot.tcl`, cable filter limited
to the PYNQ.

The CI build that stitches student source into the shell is the
resource-intensive post-submission path. A local or optional build
server can still give a student a bitstream if they do not run
Vivado themselves; that is not the official submission, and it is
not required for pre-grading on a board that already has a shell
bitstream.

The Pmod UART can still carry the MIPS / GIOS console. The ARM has its
own USB UART, below. If core 1 runs a console, it should share a UART
without stealing characters from the checker.

## Relation to the current host tests

The host-side pieces that already exist are a good draft of the checks,
and would need to be ported onto the ARM:

| Current host tool | What the ARM checker would absorb |
|---|---|
| `jtag_boot.tcl` | clock and DDR init, bitstream load, reset release |
| `jtag_load.tcl` / `jtag_run.py` | image load into DDR with word-order swap, then a start at a known address |
| `hwtest/run_stages.sh` (banner, icache, dcache, pixfeed, gpu, elip, elipbig) | functional stages, with checksums instead of a person reading GIOS |
| `perf_bench.py` | counter clear / enable / freeze, proj7 and line scenes, FPS and GPU-busy as feedback |
| `scene_check.py` | per-row framebuffer XOR, kept private to the checker |
| HDMI capture scripts | staff debug only |
| `17_baremetal` / `18_harness` console | the ARM-side program this document is describing |

The stress app that was used with test 15 is currently an uncommitted
tree under `~/cs150-1245/software/stress`. If it becomes a staff scene,
it should live in the course software set that the checker ships, not
in the student-facing cs150 tree, and any "healthy range" commentary
should be against a named shell revision.

## ARM console UART (proposal)

The ARM gets its own console, separate from the MIPS UART.

| UART | Wired to | Host side | Used by |
|---|---|---|---|
| PS UART0 (`0xE0000000`, MIO14/15, 115200 8N1) | the PYNQ-Z2 onboard FT2232 USB-UART (the micro-USB JTAG/UART port) | on UBU24 `/dev/serial/by-id/usb-Xilinx_TUL_1234-tul-if01-port0` (ttyUSB1 today; the same device has the JTAG cable on if00) | the ARM progress-checker console and its diagnostic report |
| PL UART (Pmod JA, pins Y19/Y16) | a Digilent Pmod USBUART adapter | `/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AV0KR19T-if00-port0` (ttyUSB2 today) | the student MIPS and gios |

Separating them means a student program that floods or wedges the MIPS UART cannot disturb checker
output, and the progress report is not mixed with student `printf`s. `ps7_init` already routes MIO14/15 to
UART0 and enables its clock; the app only sets the baud divisors (`BAUDGEN=124`, `BDIV=6` for the
100 MHz UART reference). Every byte printed is also appended to a log block in ARM-private DDR, so a
JTAG host can read the run without a serial port.

Commands in the console (see `17_baremetal/arm/main.c`): `help`, `info`, `harness`, `reset`, `load`,
`loadenc`, `start`, `wait`, `test`, `grade`, `mbox`, `counters`, `mem`, `cmem`. The `grade` command is a
leftover name from the earlier autograder wording; it should be renamed to something like `check` or
`progress` when that console is next edited. Until the harness block is in the bitstream the MIPS entry
still needs a host kick on the Pmod UART; `17_baremetal/kick.py` does that, paced by the console's
"READY" line. `18_harness` STARTs the MIPS from the ARM and does not need that kick.

## Encrypted course code loader (proposal)

Two related uses share the same loader:

1. **Staff programs on a student kit.** The course can hand students a bitstream-and-SD-card kit in
   which staff MIPS programs (the staged checks, stress scenes, a reference OS or game) run on the
   student's PL but are inconvenient to read or copy as plaintext. The ARM is the only place the
   plaintext exists, and only transiently.
2. **Staged unlock.** The key for check *N* is not a single term-wide secret. It is derived from the
   signatures of checks `1..N-1` as produced by this student's hardware, so a later container is not
   useful until those checks have actually passed.

Flow:

1. Staff builds an image (MIPS ELF to a flat binary) and wraps it in a
   container: `magic 'CCE1' | version | load_addr | nwords | key_id | nonce | ciphertext | tag`.
   For staged checks, the encryption or obfuscation key is the derived
   key described above, or a first-check key shipped with the shell.
2. The container lives on the SD card (or arrives over the console).
   Students receive the card image and the bitstream, never a key ring
   that opens every later check.
3. `loadenc` (console) or the checker reads the container, checks
   magic/version and `load_addr` against an allowed range (it must land
   in the course region, not in the student's own memory map), decrypts
   and verifies the tag in ARM memory, writes the plaintext into the
   PL's memory through the harness MEMLOAD feature, zeroes the ARM
   buffer, and starts the MIPS.
4. Key material: not in the SD image in the clear. Options, in rising
   effort, and all of them only an inconvenience to a determined
   student: a per-term key in the boot image; a key derived at load
   time from prior-check signatures; a key delivered by a build server
   for in-lab sessions. Zynq secure boot (AES-encrypted `BOOT.BIN` with
   a key in eFuse or BBRAM) can raise the effort further, but that is
   not required for the teaching goal.

What this does and does not protect:

- It stops casual copying and reading of staff programs from the card
  or the repo, and it makes jumping ahead inconvenient.
- It does **not** protect against a student with JTAG who can read DDR
  or the PL's memories while a program runs, or against someone who
  reverses the derived-key function. That is accepted. Teaching is the
  goal; academic conduct rules cover abuse.
- A signed or tagged manifest (image hash, shell revision, check id)
  is still worth having so a corrupted container fails cleanly, not so
  that the scheme can be called secure.

Status today: `17_baremetal` has the shell command `loadenc` and the
container constants, but `decrypt_hook()` is a placeholder (identity
copy, no key, no tag) so the plumbing and console flow can be
exercised. Nothing in the repo is encrypted yet, and staged-unlock key
derivation is not implemented.
