#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""board_test.py - test tt_um_pettit_microcomputer on the Tiny Tapeout FPGA breakout (or the chip)
with a QSPI Pmod on the bidirectional header, through the demo board's RP2350.

    python3 host/board_test.py [--port /dev/cu.usbmodemXXXX] [--freq 10000000] [--backup FILE | --restore FILE]

It needs mpremote, and on the FPGA breakout the bitstream on the board (make -C fpga upload).
For each test it holds the design in reset (its bidirectional pins are inputs then), writes a
program to the Pmod's flash from the RP2350, lets go of the pins and runs the design:

  - programs that end with a value on the output pins, compared with the model's;
  - the input ports, the timer against the clock, a jump and a call above address 4095;
  - debug mode: test/call.asm single-stepped with every view against the model, and the
    other test programs run to their halt and their registers read there.

The flash sectors it writes (SECTORS below) are overwritten: --backup saves them first.
The expanders are not tested: the Pmod has its two RAMs on those selects.
"""
import argparse
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
from microcpu import Model, assemble  # noqa: E402
from chiphost import ChipHost, run_to_halt  # noqa: E402

TOP = "tt_um_pettit_microcomputer"
SECTORS = [0x00000, 0x01000, 0x10000, 0x12000]          # the 4 KB flash sectors the tests use
TEST_DIR = os.path.join(HERE, "..", "test")


def image(rom, base=0):
    """{flash address: bytes} of a ROM whose first word is at word address `base`"""
    return {2 * base: bytes(b for w in rom for b in (w >> 8, w & 0xFF))}


def asm(name): return assemble(open(os.path.join(TEST_DIR, name + ".asm")).read())


def views(m, h, halted=1):
    """what the debug port shows for selects 0..7 (None: not compared)"""
    return [(h.out[1] << 4) | h.out[0], m.pc & 0xFF, m.pc >> 8, (m.a << 4) | (m.z << 3) | (m.c << 2) | (m.pend << 1) | halted,
            m.port, m.port2, None, (h.mem[m.port] << 4) | h.sp]


def build_tests():
    tests = []
    # programs that show their result on the pins
    for name in ("mem", "call", "sub"):
        rom = asm(name); _, m, h = run_to_halt(rom)
        tests.append(dict(kind="out", name=name, img=image(rom), want=(h.out[1] << 4) | h.out[0]))
    # a jump and a call above 4095, and back: 6 then 9 on the pins
    low = assemble("JMP 0x8000")
    high = assemble("LDI 6\n OUT 1\n CALL 0x9000\n OUT 0\n HALT")
    sub = assemble("LDI 9\n RET")
    img = {}; img.update(image(low)); img.update(image(high, 0x8000)); img.update(image(sub, 0x9000))
    tests.append(dict(kind="out", name="16-bit PC", img=img, want=0x69))
    # the input ports
    tests.append(dict(kind="ports", name="ports", img=image(assemble("loop: IN 0\n OUT 1\n IN 1\n OUT 0\n BR loop"))))
    # the timer
    tests.append(dict(kind="timer", name="timer", img=image(assemble("OUT 9\n loop: IN 11\n OUT 0\n IN 10\n OUT 1\n BR loop"))))
    # debug: single steps of call.asm
    rom = asm("call") + [0xA0] * 64; m = Model(pc_bits=16); h = ChipHost(rom + [0] * 65536, 0); steps = []
    for i in range(150):
        before = views(m, h)
        pend = m.pend; w = h.present(m); m.step(w); h.took(w, pend, m)
        steps.append((before, None if pend else w))
    tests.append(dict(kind="step", name="debug steps (call)", img=image(asm("call")), steps=steps))
    # debug: run to the halt, then the registers
    for name in ("fib", "mem", "memrw", "call", "sub", "count"):
        rom = asm(name); words, m, h = run_to_halt(rom)
        tests.append(dict(kind="final", name="debug final (%s)" % name, img=image(rom), want=views(m, h), words=words))
    return tests


BOARD = r'''
import time
from machine import Pin, SoftSPI
from ttboard.boot.demoboard_detect import DemoboardDetect
from ttboard.demoboard import DemoBoard
from ttboard.mode import RPMode
DemoboardDetect.probe(); tt = DemoBoard()
tt.shuttle.%(top)s.enable()
tt.clock_project_stop(); tt.mode = RPMode.ASIC_RP_CONTROL
tt.reset_project(True)
UIO = 25                                   # GPIO of uio[0] on TTDBv3; the next seven follow
FREQ = %(freq)d
spi = None

def take():
    """the design is in reset and has let go of the pins: drive the flash from here"""
    global spi, cs
    cs = Pin(UIO + 0, Pin.OUT, value=1)
    for p in (4, 5, 6, 7): Pin(UIO + p, Pin.OUT, value=1)      # WP, HOLD, the two RAM selects
    spi = SoftSPI(baudrate=400000, polarity=0, phase=0, sck=Pin(UIO + 3), mosi=Pin(UIO + 1), miso=Pin(UIO + 2))

def give():
    for p in range(8): Pin(UIO + p, Pin.IN)

def xfer(tx, n=0):
    cs(0); spi.write(bytes(tx)); r = spi.read(n) if n else b''; cs(1); return r

def busy():
    while xfer([0x05], 1)[0] & 1: pass

def a3(a): return [(a >> 16) & 255, (a >> 8) & 255, a & 255]

def read(addr, n): return xfer([0x03] + a3(addr), n)

def erase(addr):
    xfer([0x06]); xfer([0x20] + a3(addr)); busy()

def write(addr, data):
    for i in range(0, len(data), 256):
        xfer([0x06]); xfer(bytes([0x02] + a3(addr + i)) + data[i:i + 256]); busy()

def load(img):
    """reset the design and put a program in the flash: {address: bytes}"""
    tt.clock_project_stop(); tt.reset_project(True); take()
    for s in sorted(set(a & ~0xFFF for a in img)): erase(s)
    ok = True
    for a, d in img.items():
        write(a, d); ok = ok and read(a, len(d)) == d
    give()
    return ok

def ui(v):
    for i in range(8): Pin(17 + i, Pin.OUT, value=(v >> i) & 1)

def uo():
    v = 0
    for i in range(8): v |= Pin(33 + i, Pin.IN).value() << i
    return v

def start(v=0):
    ui(v); tt.clock_project_PWM(FREQ); tt.reset_project(False)

fails = 0
def check(name, ok, detail=''):
    global fails
    if not ok: fails += 1
    print('%%s  %%s  %%s' %% ('ok  ' if ok else 'FAIL', name, detail))
'''

T_OUT = r'''
ok = load(%(img)r); start(0); time.sleep_ms(300)
check(%(name)r, ok and uo() == %(want)d, 'flash %%s, uo_out %%02x, model %(want)02x' %% ('ok' if ok else 'BAD', uo()))
'''

T_PORTS = r'''
ok = load(%(img)r); start(0); bad = []
for v in (0x00, 0xFF, 0x5A, 0xA5, 0x81, 0x7E, 0x13, 0xC6):
    ui(v); time.sleep_ms(5)
    got = uo(); want = ((v & 15) << 4) | (v >> 4)
    if got != want: bad.append('%%02x->%%02x' %% (v, got))
check(%(name)r, ok and not bad, 'wrong: ' + ' '.join(bad) if bad else '8 values')
'''

T_TIMER = r'''
ok = load(%(img)r); start(0)
# IN 11 (the low nibble of uo_out) counts every 2^20 clocks: time 8 of its steps
def edge():
    v = uo() & 15
    while uo() & 15 == v: pass
    return time.ticks_us()
edge(); t0 = edge()
for i in range(8): t1 = edge()
per = time.ticks_diff(t1, t0) / 8
want = (1 << 20) / FREQ * 1e6
check(%(name)r, ok and abs(per - want) < 0.05 * want, 'a count of IN 11 every %%.1f ms, %%.1f ms expected at %%d Hz' %% (per / 1000, want / 1000, FREQ))
'''

T_DEBUG = r'''
def view(sel, halt=1):
    ui((halt << 3) | sel); time.sleep_us(50)
    return uo()

def enter(img):
    """debug mode: ui_in = A8h through the reset and the memory clear; it starts halted"""
    ok = load(img); start(0xA8); time.sleep_ms(5)
    return ok
'''

T_STEP = r'''
ok = enter(%(img)r); steps = %(steps)r; bad = None
for i, (want, ins) in enumerate(steps):
    got = [view(s) for s in range(8)]
    for s in range(8):
        if want[s] is not None and got[s] != want[s] and bad is None: bad = 'step %%d view %%d: %%02x, model %%02x' %% (i, s, got[s], want[s])
    ui(0x18); time.sleep_us(300); ui(0x08); time.sleep_us(100)        # step
    if ins is not None and view(6) != ins and bad is None: bad = 'step %%d: the instruction view %%02x, model %%02x' %% (i, view(6), ins)
    if bad: break
check(%(name)r, ok and bad is None, bad or '%%d steps, 7 views each' %% len(steps))
'''

T_FINAL = r'''
ok = enter(%(img)r); ui(0x00); time.sleep_ms(%(wait)d)       # run until it has halted: 110 clocks a word at most
want = %(want)r; got = [view(s) for s in range(8)]
bad = ['view %%d: %%02x, model %%02x' %% (s, got[s], want[s]) for s in range(8) if want[s] is not None and got[s] != want[s]]
check(%(name)r, ok and not bad, '; '.join(bad) if bad else 'PC %%02x%%02x  A,flags %%02x  R1:R0 %%02x  R3:R2 %%02x' %% (got[2], got[1], got[3], got[4], got[5]))
'''

BACKUP = r'''
tt.clock_project_stop(); tt.reset_project(True); take()
print('ID', xfer([0x9F], 3).hex())
for s in %(sectors)r:
    d = read(s, 4096)
    for i in range(0, 4096, 64): print('D %%06x %%s' %% (s + i, d[i:i + 64].hex()))
give()
'''

RESTORE = r'''
img = %(img)r
tt.clock_project_stop(); tt.reset_project(True); take()
ok = True
for s in sorted(img):
    erase(s); write(s, img[s]); ok = ok and read(s, 4096) == img[s]
give()
print('restore', 'ok' if ok else 'FAILED')
'''


def run_on_board(port, script):
    with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as f: f.write(script); path = f.name
    out = subprocess.run(["mpremote", "connect", port, "run", path], capture_output=True, text=True)
    os.unlink(path)
    return out.stdout + out.stderr


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="auto"); ap.add_argument("--freq", type=int, default=10000000)
    ap.add_argument("--backup"); ap.add_argument("--restore"); ap.add_argument("--only", default="")
    a = ap.parse_args()
    head = BOARD % dict(top=TOP, freq=a.freq)
    if a.backup:
        out = run_on_board(a.port, head + BACKUP % dict(sectors=SECTORS)); data = {}
        for line in out.splitlines():
            if line.startswith("ID "): print("flash", line)
            if line.startswith("D "): _, addr, hx = line.split(); data[int(addr, 16)] = bytes.fromhex(hx)
        if len(data) != len(SECTORS) * 64: sys.exit("backup failed:\n" + out[-2000:])
        with open(a.backup, "wb") as f:
            for s in SECTORS: f.write(s.to_bytes(4, "little") + b"".join(data[s + i] for i in range(0, 4096, 64)))
        print("%s: %d sectors" % (a.backup, len(SECTORS))); return
    if a.restore:
        raw = open(a.restore, "rb").read(); img = {}
        for i in range(0, len(raw), 4100): img[int.from_bytes(raw[i:i + 4], "little")] = raw[i + 4:i + 4100]
        print(run_on_board(a.port, head + RESTORE % dict(img=img)).strip().splitlines()[-1]); return
    script = head; debug = False
    for t in build_tests():
        if a.only and a.only not in t["name"]: continue
        if t["kind"] in ("step", "final") and not debug: script += T_DEBUG; debug = True
        if t["kind"] == "final": t["wait"] = 100 + t["words"] * 110 * 1000 // a.freq
        script += {"out": T_OUT, "ports": T_PORTS, "timer": T_TIMER, "step": T_STEP, "final": T_FINAL}[t["kind"]] % t
    script += "\nprint('RESULT %d failures' % fails)\n"
    out = run_on_board(a.port, script)
    lines = [l for l in out.splitlines() if l.startswith(("ok ", "FAIL", "RESULT", "Traceback", "  File")) or "Error" in l]
    print("\n".join(lines) if lines else out[-3000:])
    if "RESULT 0 failures" not in out: sys.exit(1)


if __name__ == "__main__":
    main()
