# Open questions and brainstorming

Nothing in this file is decided. Some items are questions Erik raised
and has not closed. Others are **staff proposals that Erik has not
confirmed**; those are labeled as such and must not be treated as
course policy.

Decisions are in [DECISIONS.md](DECISIONS.md). Development actions
are in [ACTIONS.md](ACTIONS.md).

## Shell repo shape

Erik asked whether the harness and shell should develop on a
**separate branch in parallel**, or in a **separate sub-repo**. He
was not sure. A staff proposal is a **separate `course150-shell`
repo** with tagged releases, plus a per-semester student skeleton
that pins one release (submodule or vendored locked netlist / DCP),
while `pynq150` stays the staff R&D bench. That layout is **not
agreed**. What is agreed is only that the shell/harness line stays
separate from per-lab skeleton releases ([DECISIONS.md](DECISIONS.md),
[ACTIONS.md](ACTIONS.md) A6).

## Foreshadowed hypervisor slots

Erik agreed to foreshadow later hypervisor-style control (MIPS, UART,
GPU) and said corrections can be made as necessary. What is still
open is the **exact reserved feature list** (halt/step, register
read, GPU pause, and so on) and how much of it appears in the first
shell release versus remaining reserved-and-tied-off. See
[harness.md](harness.md) types 7–15, which are a prototype, not a
freeze.

## Central management of the checker

Erik said use of the checker **might be centrally managed, but
likely not**. Treat "not centrally managed" as a lean, not a
decision. Pre-grading has to work on a student's own board either
way.

## edX or self-paced home use

Erik said it would be **ideal** if the course could eventually be
released on **edX**, or for **home-based and independent** progress,
with free tools and a PYNQ-Z2. That is a goal under discussion, not
a commitment to ship an edX course. A staff sketch of a self-paced
mode (local checker only, no required CI or TA interview, optional
hosted autograder) is in
[progress_checker.md](progress_checker.md#autograder-service-and-toolchain)
and is **not decided**.

## Introducing SystemVerilog in an intro course

Erik asked whether it is time to introduce students to
**SystemVerilog**, or whether that should still be left out of an
essentially intro course. This is open.

A **staff proposal, not confirmed**: keep **Verilog-2005** for the
first lab or labs, then introduce a **synthesizable SystemVerilog
subset** in later labs (`logic`, `always_ff` / `always_comb`, `enum`,
`typedef` / `struct packed`, and `interface` for shell ports), and
allow **SV assertions** and simple classes in testbenches. Leave out
**UVM**, constrained-random, and covergroups.

**Caveat:** Icarus Verilog's SystemVerilog support is partial (its
own README describes a slowly growing subset, not the full IEEE 1800
language). Verilator compiles a synthesizable subset and is not an
event-driven drop-in for every bench. Any required subset has to
**pass Icarus, Verilator, and xsim** in the CI matrix. That
portability rule, including a Verilog-2005 default until a subset is
agreed, is already described in
[progress_checker.md](progress_checker.md#autograder-service-and-toolchain).

## Staff proposals Erik has not confirmed

- **Shell-owned vs student design space** for performance wins that
  came from the staff work (MIG row-bank-column on the Arty, the
  PYNQ HP2 display-read split, adapter burst length, PixelFeeder
  priority). A staff "reasonable default" was to lock map, ports,
  clocks, HDMI, and burst rules in the shell, and leave LineEngine /
  GPU work to students. **Not decided.** Measurements are summarized
  in the previous README discussion and in the pynq150 test 13–16
  result files.
- **Board farm** vs trusting a report from the student's board for
  post-submission on-board checks. A farm is a staff suggestion, not
  a requirement Erik stated. Worker-pool and queue *shape* (rate
  limits and a queue themselves are decided) is also still design
  work.
- **Staged-unlock key derivation**, for example a hash of signatures
  or checksums the student's hardware produces, and the specific
  container format. Erik required that later checks only become
  useful after earlier ones pass, and that obfuscation is light, not
  secure. The key-derivation scheme is a staff proposal.
- **Tag naming and timing** (`submit/lab<NN>/<k>`, annotated-tag
  time vs push time vs commit time). Submission *by tag or similar*,
  and "most recent before the due date," are decided; the convention
  is not.
- **Whether staff review or grade student-authored testbenches**,
  and how much of the staff bench suite is visible to students
  without gold results.
- **Autograder hosting and cost**, who runs workers, and **which
  Vivado version to pin** (the staff tree today uses 2019.1; AMD's
  no-cost tier changed between 2025.2 ML Standard and 2026.1 Basic).
- **Hidden tests** in staff grading mode, **AXI timeout / firewall**
  details, a **proposed lab sequence** mapped to pynq150 tests 05–15,
  and whether **core 1** hosts a GIOS-style console.
- **Mailbox location** in the shipping map (`18_harness` prototypes
  aliases at `0x800000A0–BC`).
- **Interview logistics** (length, rubric, in person or remote) and
  the **scope of AI review**.
