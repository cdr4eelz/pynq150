# Course design for PL-only labs on the PYNQ-Z2

This folder holds the design conversation between Erik (the course
designer) and the pynq150 / proj150 work, for a successor to Berkeley
CS150 on the PYNQ-Z2. Nothing here is a shipped course, and nothing
in this folder is committed unless Erik asks for a commit.

On 2026-11-28 Erik asked that his comments be kept in three
categories, and then approved restructuring the docs that way:

| Category | File | What belongs there |
|---|---|---|
| (a) Actions | [ACTIONS.md](ACTIONS.md) | Imperative development work (bare-metal JTAG then SD boot, ARM console, harness, UART tap, foreshadowing, shell line separate from skeleton releases), with current status |
| (b) Decisions | [DECISIONS.md](DECISIONS.md) | Design Erik has stated: PL-only students in a course shell, progress checker for learning, milestone hints, vvizard, two grading modes, git-tag autograder, free baseline tools, per-lab skeleton releases |
| (c) Open questions | [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md) | Brainstorming and **unconfirmed staff proposals**, including repo shape, edX / self-paced release, and whether to introduce SystemVerilog |

If a later document contradicts those three files on what is decided,
the three files win. Detailed mechanisms in
[progress_checker.md](progress_checker.md),
[shell_interface.md](shell_interface.md), and
[harness.md](harness.md) are proposals unless [DECISIONS.md](DECISIONS.md)
says otherwise.

## Short overview

Students write Verilog for a frozen region of the PYNQ-Z2 fabric
(MIPS, caches, GPU, and perhaps later the memory path). A course
shell owns clocks, DDR, HDMI, and the ARM-side supervision. A
**progress checker** on the ARM helps the student through milestones
and can also feed TA and instructor grading. Students pre-check on
their own board, submit with a git tag, and, on a campus offering,
discuss the code in a brief TA interview. They get **vvizard** so
MIPS and C are not the bottleneck; they also write their own Verilog
testbenches. The baseline simulators are Icarus, Verilator, and
Vivado `xsim`.

```mermaid
flowchart TB
  subgraph PS [Zynq PS, course shell]
    G["ARM core 0\nprogress checker"]
  end
  AXI["AXI + harness"]
  subgraph SHELL [Course shell in the PL]
    H["Harness, HDMI, adapter, counters"]
  end
  subgraph STU [Student region]
    CPU["MIPS, caches, GPU"]
  end
  DDR[("DDR")]
  G --> AXI --> H
  H --> STU
  H --> DDR
  G --> DDR
```

## Other files in this folder

| File | Contents |
|---|---|
| [progress_checker.md](progress_checker.md) | Detailed checker, submission flow, autograder service, and toolchain notes. Contains unconfirmed proposals; see [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md). Earlier name: `autograder.md`. |
| [shell_interface.md](shell_interface.md) | Proposed frozen student-facing ports, still a proposal for a shipping shell. |
| [harness.md](harness.md) | Fabric harness register map and software structure, as prototyped in `18_harness`. Another worker may be editing this file alongside that build. |
| [autograder.md](autograder.md) | Stub pointing at `progress_checker.md`. |

vvizard, described from its own README in the cs150 tree
(`extern/vvizard`, GitHub `cdr4eelz/vvizard`), is a host emulator for
the CS150 MIPS150 system. It does not model cache, stall, or GPU-busy
timing, so it is for software bring-up, not a substitute for on-board
checks or for student Verilog testbenches.
