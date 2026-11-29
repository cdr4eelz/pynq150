#!/bin/bash
# run.sh - Phase-2 runner: JTAG boot + bare-metal autograde with the host kick, logs to logs/.
#   ./run.sh [autograde|boot]   autograde (default): kick.py (paced by the PS UART) in the background + xsct --autorun
#                               boot: only bring up the PL and start the console (talk to it on the PS UART)
# Preconditions: nothing else is driving the PYNQ (no vivado/xsct/python bench on cable 1234-tulA), board in JTAG boot mode.
# Never touches the XUPV5. Never kills anything: xsct and kick.py exit on their own.
cd "$(dirname "$0")" || exit 1
mode=${1:-autograde}
ts=$(date +%Y%m%d_%H%M%S)
if pgrep -af 'xsct|vivado|perf_bench|stress_bench|gios_uart|jtag_run' | grep -v "$$" | grep -v pgrep | grep -qv 'hw_server'; then
  echo "something else may be using the board:"; pgrep -af 'xsct|vivado|perf_bench|stress_bench|gios_uart|jtag_run' | cut -c1-160; exit 2
fi
if [ "$mode" = boot ]; then
  /tools/Xilinx/SDK/2019.1/bin/xsct run_baremetal.tcl 2>&1 | tee logs/boot_$ts.log
else
  python3 kick.py --count 4 --log logs/kick_$ts.log > logs/ps_console_$ts.log 2>&1 &
  kp=$!
  sleep 1
  /tools/Xilinx/SDK/2019.1/bin/xsct run_baremetal.tcl --autorun --wait 240 2>&1 | tee logs/autograde_$ts.log
  wait $kp
  echo "--- PS UART console as seen by kick.py ---"; cat logs/ps_console_$ts.log
fi
