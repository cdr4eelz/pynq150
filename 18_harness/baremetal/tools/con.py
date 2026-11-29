#!/usr/bin/env python3
"""con.py CMD [CMD...] - type commands into the ARM console on PS UART0 (PYNQ onboard USB-UART, ttyUSB1) and
print what comes back until the next `arm> ` prompt (or --tmo seconds). Never opens the XUPV5 port."""
import argparse, os, sys, time, serial
PORT = "/dev/serial/by-id/usb-Xilinx_TUL_1234-tul-if01-port0"
ap = argparse.ArgumentParser(); ap.add_argument("cmds", nargs="+"); ap.add_argument("--tmo", type=float, default=30)
ap.add_argument("--log"); a = ap.parse_args()
if "FTELAF9K" in os.path.realpath(PORT) or os.path.realpath(PORT).endswith("ttyUSB3"): sys.exit("refusing XUPV5")
s = serial.Serial(PORT, 115200, timeout=0.05); log = open(a.log, "a") if a.log else None
s.write(b"\r"); time.sleep(0.3); s.read(65536)
for c in a.cmds:
    s.write(c.encode() + b"\r"); buf = ""; t = time.time() + a.tmo
    while time.time() < t:
        d = s.read(4096).decode("latin-1")
        if d:
            buf += d; sys.stdout.write(d); sys.stdout.flush()
            if log: log.write(d)
            if buf.rstrip().endswith("arm>"): break
    print()
