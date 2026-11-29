# Action items (development)

These are imperative things to do while building the course infrastructure
on the PYNQ. Erik stated them as work to carry out, not as syllabus text.
Status is as of 2026-11-28 on UBU24. This file is not a commit log; update
status when the work moves.

The detailed design of the ARM console and the harness lives in
[progress_checker.md](progress_checker.md) and [harness.md](harness.md).
Decisions that constrain this work are in [DECISIONS.md](DECISIONS.md).
Open questions are in [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md).

| # | Action | Status |
|---|---|---|
| A1 | Experiment on the PYNQ in **bare metal first, loaded over JTAG**. Try **SD-card boot later**. | JTAG bare metal is done in `17_baremetal` (console on the PS USB UART, four-test run on build 16). SD-card boot has not been tried. |
| A2 | Build the ARM bare-metal app as a **command console on the board's own USB UART** (PS UART0), with a **loader for obfuscated / "encrypted" course code**. The first version may use a placeholder decrypt hook. | Done as a first version in `17_baremetal`: console commands include `load` / `loadenc` / `start` / `reset` / `counters`. `loadenc` is still an identity copy (no key, no tag). |
| A3 | Build a **fabric harness** so the ARM can manipulate and monitor the student region: an extensible, discoverable register block that can grow without breaking older software. | **In progress** in `18_harness` (AXI-Lite on `M_AXI_GP0`, discovery table, RESET / START, cache invalidate). Do not disturb that build. |
| A4 | Add a **UART interposer** in the harness, between the Pmod UART pins and the student's UART, that can sniff both directions and inject bytes. After reset it should pass traffic straight through. | Part of the `18_harness` work (feature type 6). In progress with A3. |
| A5 | **Foreshadow** full harness function early, including later hypervisor-style control over the student MIPS, UART, and GPU, rather than growing the published student interface lab by lab. Corrections can be made later. Erik agreed to this approach; see [DECISIONS.md](DECISIONS.md). Exact reserved slots are still adjustable: [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#foreshadowed-hypervisor-slots). | Reserved types 7–15 are described in [harness.md](harness.md). Implementation of the hypervisor features themselves is later. |
| A6 | Develop the **harness and course shell on a line separate from the per-lab skeleton releases**. The skeleton is released one lab at a time; students pull and merge from upstream. Whether that separate line is a branch or its own repo is still open. | Not started as a standalone repo or long-lived branch. `pynq150` remains the staff R&D bench. See [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#shell-repo-shape). |
