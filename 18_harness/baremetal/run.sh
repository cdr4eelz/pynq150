#!/bin/bash
# run.sh (18_harness/baremetal) - JTAG boot + bare-metal autograde through the fabric harness, logs to logs/.
#   ./run.sh [autograde|boot]   autograde (default): xsct --autorun (no kick.py: the harness STARTs the MIPS)
#                               boot: only bring up the PL and start the console (talk to it on the PS UART)
# Preconditions: nothing else is driving the PYNQ (no vivado/xsct/python bench on cable 1234-tulA), board in JTAG boot mode.
# Never touches the XUPV5. Never kills anything.
cd "$(dirname "$0")" || exit 1
mode=${1:-autograde}
ts=$(date +%Y%m%d_%H%M%S)
if pgrep -af 'xsct|vivado|perf_bench|stress_bench|gios_uart|jtag_run|kick.py' | grep -v "$$" | grep -v pgrep | grep -qv 'hw_server'; then
  echo "something else may be using the board:"; pgrep -af 'xsct|vivado|perf_bench|stress_bench|gios_uart|jtag_run|kick.py' | cut -c1-160; exit 2
fi
if [ "$mode" = boot ]; then
  /tools/Xilinx/SDK/2019.1/bin/xsct run_baremetal.tcl 2>&1 | tee logs/boot_$ts.log
else
  /tools/Xilinx/SDK/2019.1/bin/xsct run_baremetal.tcl --autorun --wait 120 2>&1 | tee logs/autograde_$ts.log
fi
