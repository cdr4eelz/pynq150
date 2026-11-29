# Decisions and design (Erik)

This file records design Erik has stated, in his words' substance, not
proposals from the staff-side discussion that he has not confirmed.
Unconfirmed ideas are in [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md).
Development work that follows from these decisions is in
[ACTIONS.md](ACTIONS.md).

Supporting detail (register maps, toolchain license notes, console
commands) is in [progress_checker.md](progress_checker.md),
[shell_interface.md](shell_interface.md), and [harness.md](harness.md).
Those files also contain unconfirmed proposals; they should not be
read as if every mechanism were decided here.

## Students and the shell

Students focus on **PL Verilog**, working from **course-provided
skeleton code**, in the style of Berkeley CS150 (MIPS CPU, caches,
GPU / line engine, memory). The course provides a **shell** around
that region (PS7, DDR, clocks, HDMI, AXI ports, and the ARM-side
supervision). Students do not own board bring-up.

## Progress checker (learning first)

The ARM-side program was earlier called an autograder. Erik clarified
that its purpose is **less about grading the students' work and more
about assisting them in making progress**. Teaching is the goal, and
the students' goal is to learn. Standard **academic conduct** rules
apply.

It should be **virtually useless if used to jump ahead** to a
solution: later checks only become useful after earlier tests pass.
The **"encryption" / obfuscation** of staff images is only to make
abuse inconvenient, not to be cryptographically secure.

The checker should **step along** with the student and can **prompt
or hint**, but only at **milestone granularity**. Students are
**expected to author Verilog testbenches** to help themselves
implement the Verilog; the checker must not assist with every minute
step.

## The same tests, plus staff suites, and vvizard

The checker's tests should also be **usable during TA and instructor
grading**, along with a staff suite of **testbench** tests, **code**
(software) tests, and **simulation in vvizard**.

Students **get access to vvizard** because it helps them avoid having
MIPS assembly or C impede learning the ins and outs of FPGA
development.

## Two grading modes, submission, review, interview

There will ultimately be **at least two grading modes**:

1. **Pre-grading:** the student tries to get their work to pass basic
   tests before submission, on their own board.
2. **Submission via git:** a CI-like autograder picks up the
   submission based on a **tag** (or similar), and may run a
   **resource-intensive** check.

The **most recent submission prior to the due date** is the student
submission, **barring instructor intervention** (extensions or
overrides). A submission is subjected to **automatic checks, AI
review, and human examination as necessary**. For **most labs, a
functional submission is sufficient**, though the student **must
discuss the code with a TA in a brief interview**.

## Autograder service and free baseline tools

The CI-style check is a classic autograder approach (Erik has assisted
with this in prior academic work). It involves **rate-limiting
submissions** and **managing a submission queue**.

The **baseline tools should be sufficient without paid EDA licenses**:
open-source **Icarus Verilog** and **Verilator**, plus AMD Vivado's
bundled simulator (the modern name is **Vivado Simulator / `xsim`**;
ISim was the ISE tool). **VCS or other proprietary simulators**, when
a campus has license servers, are optional and must not be required.
License facts and a proposed CI matrix are documented in
[progress_checker.md](progress_checker.md#autograder-service-and-toolchain);
which Vivado version to pin is still open.

## Skeleton releases

The **skeleton is released a piece at a time** as the course
advances. Students **pull and merge from upstream**. The harness and
shell **need not track** that lab-by-lab schedule; corrections to the
shell can be made as necessary. Erik **agreed to foreshadowing** the
harness (including later hypervisor-style control), with corrections
as needed.

How the shell is stored in git (a parallel branch vs a separate
repo) is not decided; see [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md#shell-repo-shape).
