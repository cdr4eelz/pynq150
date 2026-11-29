#!/usr/bin/env python3
"""kick.py - host-side stand-in for the missing ARM->PL UART path (17_baremetal).

The 15_hp2_split bitstream has no M_AXI_GP0 and no UART-inject register, so the ARM cannot type
`jal <entry>` into gios. This script does that on the PL Pmod UART. By default it is paced by the
ARM console: each time the PS UART0 (onboard FTDI, Xilinx TUL 1234-tul if01) prints "READY: waiting for host kick",
it syncs gios on the Pmod UART and sends `jal <entry>` once (the entry address comes from the READY line: each run uses a fresh memory region). Pass --count N tests (default 4: the table in main.c).

  kick.py [--count 4] [--pmod PORT] [--ps PORT] [--log F]      paced by the ARM console (needs the PS UART)
  kick.py --now [--entry ADDR] [--pmod PORT]                   sync gios and send one jal right now

It only opens the PYNQ ports (by-id AV0KR19T Pmod adapter = ttyUSB2, Xilinx_TUL_1234-tul-if01 = ttyUSB1)
and refuses the XUPV5 (FTELAF9K / ttyUSB3). It never writes to the PS UART, so a person can still not
share it with a terminal while this runs; the PS UART bytes are only read and echoed to the log.
"""
import argparse, os, re, sys, time
import serial

PMOD = "/dev/serial/by-id/usb-FTDI_FT232R_USB_UART_AV0KR19T-if00-port0"   # PL UART (gios), ttyUSB2
PS   = "/dev/serial/by-id/usb-Xilinx_TUL_1234-tul-if01-port0"            # PS UART0 via onboard FTDI, ttyUSB1
XUPV5 = ("FTELAF9K", "ttyUSB3")                                           # never open
ENTRY = "10200000"      # default; the ARM console prints the per-run address in its READY line

def check(p, must):
    rp = os.path.realpath(p)
    if any(x in p or x in rp for x in XUPV5): sys.exit("refusing: %s is the XUPV5" % p)
    if must not in p: sys.exit("refusing: %s is not the expected PYNQ port (%s)" % (p, must))

def drain(ser, secs, until=None, log=None):
    buf, end = "", time.time() + secs
    while time.time() < end:
        d = ser.read(4096).decode("latin-1")
        if d:
            buf += d
            if log: log.write(d); log.flush()
            if until and until in buf: return buf, True
    return buf, False

def kick(pmod, log, entry=ENTRY):
    for ch in "\r": pmod.write(ch.encode())
    buf, ok = drain(pmod, 5.0, "> ", log)
    if not ok:
        for _ in range(3):                     # gios may still be printing its banner
            pmod.write(b"\r"); buf, ok = drain(pmod, 2.0, "> ", log)
            if ok: break
    if not ok:
        print("kick: no gios prompt on the Pmod UART", flush=True); return False
    for ch in "jal %s\r" % entry:
        pmod.write(ch.encode()); time.sleep(0.004)
    print("kick: sent jal %s" % entry, flush=True)
    drain(pmod, 1.0, None, log)
    return True

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--entry", default=ENTRY)
    ap.add_argument("--count", type=int, default=4)
    ap.add_argument("--now", action="store_true")
    ap.add_argument("--pmod", default=PMOD)
    ap.add_argument("--ps", default=PS)
    ap.add_argument("--log", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs", "kick.log"))
    ap.add_argument("--timeout", type=float, default=300.0)
    a = ap.parse_args()
    check(a.pmod, "AV0KR19T")
    os.makedirs(os.path.dirname(a.log), exist_ok=True)
    log = open(a.log, "a"); log.write("\n#### %s\n" % time.strftime("%F %T %Z"))
    pmod = serial.Serial(a.pmod, 115200, timeout=0.05)
    if a.now:
        sys.exit(0 if kick(pmod, log, a.entry) else 1)
    check(a.ps, "Xilinx_TUL_1234-tul")
    ps = serial.Serial(a.ps, 115200, timeout=0.05)
    done, buf, end = 0, "", time.time() + a.timeout
    while done < a.count and time.time() < end:
        d = ps.read(4096).decode("latin-1")
        if not d: continue
        sys.stdout.write(d); sys.stdout.flush(); log.write(d); log.flush()
        buf += d
        while True:
            m = re.search(r"READY: waiting for host kick, `jal ([0-9a-fA-F]{8})`", buf)
            if not m: break
            buf = buf[m.end():]
            time.sleep(0.5)
            kick(pmod, log, m.group(1)); done += 1
        buf = buf[-300:]
    # keep echoing the ARM console until the scorecard (or timeout)
    tail_end = time.time() + 60
    while time.time() < tail_end and "SCORECARD" not in buf:
        d = ps.read(4096).decode("latin-1")
        if d:
            sys.stdout.write(d); sys.stdout.flush(); log.write(d); log.flush(); buf += d
    print("\nkick.py: %d kick(s) sent" % done)

if __name__ == "__main__":
    main()
