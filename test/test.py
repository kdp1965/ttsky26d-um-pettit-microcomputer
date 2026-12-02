# SPDX-FileCopyrightText: © 2026 Ken Pettit
# SPDX-License-Identifier: Apache-2.0
"""The MicroComputer against tools/microcpu.py's model of the CPU and a model of the host that is now on the chip.

Every word the chip reads from the flash is checked: its address (the PC, so every branch and jump), the output
pins, and at RTL the registers and flags.  The programs are test/*.asm and random ROMs."""
import collections
import os
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ValueChange

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
from microcpu import Model, assemble  # noqa: E402
from chiphost import ChipHost, KEYS_ASM, KEYMAP  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
GL = os.environ.get("GATES") == "yes"
N_RANDOM = int(os.environ.get("N_RANDOM", "60"))
WORDS = int(os.environ.get("WORDS", "250"))


COVER = collections.Counter()


def kind(w):
    op, n = w >> 4, w & 15
    if op == 15: return ("JMP", "JZ", "JNZ", "JC", "JNC", "CALL", "RET", "JPX")[n & 7]
    if op == 14: return "LDM" if n == 15 else "IN"
    if op == 9: return "STM" if n == 15 else "STN" if n == 14 else "OUT" if n >= 4 else "shift"
    if op >= 10: return "branch"
    return "alu"


def random_rom(rnd, biased):
    """65536 random words.  Biased: few page branches (a random walk dies in their loops), more jumps, calls and memory."""
    rom = [rnd.randrange(65536) for _ in range(65536)]
    if biased:
        for i in range(65536):
            x = rnd.random()
            if x < 0.12: w = 0xF0 | rnd.randrange(8)                  # a jump: the next word is its address
            elif x < 0.20: w = 0x9E | rnd.randrange(2)                # STN STM
            elif x < 0.27: w = 0xEF                                   # LDM
            elif x < 0.30: w = (10 + rnd.randrange(4)) << 4 | rnd.randrange(16)
            else: w = rnd.choice([0, 1, 2, 3, 4, 5, 6, 7, 8, 8, 8, 9, 14]) << 4 | rnd.randrange(16)
            rom[i] = (rom[i] & 0xFF00) | w
    # the start of the ROM: no branch or jump, so that the walk does not die at once
    for i in range(24): rom[i] = (rom[i] & 0xFF00) | rnd.choice([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 14]) << 4 | (rom[i] & 15)
    # IN 9, 10 and 11 are the timer, which the model does not have: IN 12 instead (test_timer has them)
    rom = [(w & ~15) | 12 if (w & 0xF0) == 0xE0 and 9 <= (w & 15) <= 11 else w for w in rom]
    return rom


def write_roms(roms):
    os.makedirs(os.path.join(HERE, "roms"), exist_ok=True)
    for k, rom in enumerate(roms):
        with open(os.path.join(HERE, "roms", "rom_%d.hex" % k), "w") as f:
            for w in rom: f.write("%02x\n%02x\n" % (w >> 8, w & 0xFF))


async def run_rom(dut, k, rom, ui, words, stop_at_halt=False, xin=0):
    """Reset, run `words` words of ROM k and check each.  -> (checks, the model, the host model)"""
    dut.rst_n.value = 0
    dut.ui_in.value = ui
    dut.exp_in.value = xin
    dut.flash.sel.value = -1                     # the model loads a ROM when sel changes
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = k
    await ClockCycles(dut.clk, 3)
    assert dut.uio_oe.value == 0, "the bidirectional pins must be inputs in reset"
    dut.rst_n.value = 1
    m = Model(pc_bits=16); h = ChipHost(rom, ui, xin); checks = 0
    for i in range(words):
        await ValueChange(dut.flash.words)       # the word has been read
        where = "rom %d word %d pc %04x" % (k, i, m.pc)
        assert int(dut.flash.word_addr.value) == 2 * m.pc, "%s: read at %x" % (where, int(dut.flash.word_addr.value))
        assert int(dut.uo_out.value) == (h.out[1] << 4) | h.out[0], "%s: uo_out %02x" % (where, int(dut.uo_out.value))
        assert int(dut.expa.latch.value) >> 4 == sum(v << (4 * i) for i, v in enumerate(h.out[2:])), \
            "%s: the output expander has %07x" % (where, int(dut.expa.latch.value) >> 4)
        checks += 3
        if i == 0:                               # the set-up after the reset
            assert int(dut.expa.conf.value) == 1 and int(dut.expa.cfg.value) == int("55" * 7, 16), "%s: output expander set-up" % where
            assert int(dut.expb.conf.value) == 1 and int(dut.expb.cfg.value) == int("ff" * 7, 16), "%s: input expander set-up" % where
            assert str(dut.expa.drive.value) == "0" * 28, "%s: the outputs after the set-up: %s" % (where, dut.expa.drive.value)
        if not GL:
            c = dut.user_project.u_core
            got = (int(c.a.value), int(c.r0.value), int(c.r1.value), int(c.r2.value), int(c.r3.value),
                   int(c.c.value), int(c.z.value), int(c.pend.value))
            want = (m.a, m.r[0], m.r[1], m.r[2], m.r[3], m.c, m.z, m.pend)
            assert got == want, "%s: A R0..R3 C Z pend %s, model %s" % (where, got, want)
            checks += 8
        pc, pend = m.pc, m.pend
        ui_w = h.present(m); m.step(ui_w); h.took(ui_w, pend, m)
        if not pend: COVER[kind(rom[pc] & 0xFF)] += 1
        if stop_at_halt and not pend and m.pc == pc: break
    assert int(dut.flash.errors.value) == 0, "a flash command that is not 03h"
    assert int(dut.expa.errors.value) == 0 and int(dut.expb.errors.value) == 0, "a bad frame to an expander"
    assert int(dut.emu_bad.value) == 0, "pmod/max7301_emu.v differs from the model of the MAX7301"
    return checks, m, h


def pad(rom): return rom + [0xA0 | (i & 15) for i in range(len(rom), 65536)]     # HALT everywhere else


@cocotb.test()
async def test_programs(dut):
    """The programs of the MicroCPU's own test bench."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    names = ["fib", "mem", "call", "count", "sub", "memrw"]
    roms = [pad(assemble(open(os.path.join(HERE, n + ".asm")).read())) for n in names]
    write_roms(roms)
    total = 0
    for k, (n, rom) in enumerate(zip(names, roms)):
        checks, m, h = await run_rom(dut, k, rom, 0x5A, 3000, stop_at_halt=True)
        dut._log.info("%s: %d checks, R1:R0 = %d, out = %x %x" % (n, checks, m.port, h.out[1], h.out[0]))
        total += checks
        if n == "fib": assert m.port == 233
    words, cmds = int(dut.flash.words.value), int(dut.flash.cmds.value)
    dut._log.info("%d words in %d read commands" % (words, cmds))
    assert cmds < words // 2, "the flash is not read sequentially"
    dut._log.info("%d checks, 0 failures" % total)


@cocotb.test()
async def test_ports(dut):
    """IN 0, IN 1 -> OUT 1, OUT 0, with the inputs changing."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    rom = pad(assemble("loop: IN 0\n OUT 1\n IN 1\n OUT 0\n BR loop\n"))
    write_roms([rom])
    dut.rst_n.value = 0; dut.flash.sel.value = -1; dut.ui_in.value = 0; dut.exp_in.value = 0
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    rnd = random.Random(3); checks = 0
    for i in range(20):
        v = rnd.randrange(256); dut.ui_in.value = v
        for _ in range(12): await ValueChange(dut.flash.words)
        assert int(dut.uo_out.value) == ((v & 15) << 4) | (v >> 4), "ui_in %02x -> uo_out %02x" % (v, int(dut.uo_out.value))
        checks += 1
    dut._log.info("%d checks, 0 failures" % checks)


@cocotb.test()
async def test_random(dut):
    """Random ROMs: every word is something, so the walk meets every instruction with every state."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    rnd = random.Random(1)
    roms = [random_rom(rnd, k % 3 != 0) for k in range(N_RANDOM)]
    write_roms(roms)
    total = 0
    for k, rom in enumerate(roms):
        ui = rnd.randrange(256)
        if ui == 0xA8: ui = 0xA9                 # A8h at a reset is debug mode
        checks, m, h = await run_rom(dut, k, rom, ui, WORDS, xin=rnd.randrange(1 << 28))
        total += checks
    dut._log.info("instructions run: " + ", ".join("%s %d" % kv for kv in sorted(COVER.items())))
    for name in ("JMP", "JZ", "JNZ", "JC", "JNC", "CALL", "RET", "JPX", "LDM", "STM", "STN", "IN", "OUT", "shift", "branch", "alu"):
        assert COVER[name] >= 20, "the tests ran %s only %d times" % (name, COVER[name])
    dut._log.info("%d ROMs, %d checks, 0 failures" % (N_RANDOM, total))


@cocotb.test()
async def test_debug(dut):
    """Debug mode: halted at the first word, single steps with every view against the model, then free running."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    rom = pad(assemble(open(os.path.join(HERE, "call.asm")).read()))
    write_roms([rom])
    dut.rst_n.value = 0; dut.flash.sel.value = -1; dut.ui_in.value = 0xA8; dut.exp_in.value = 0
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    base = int(dut.flash.words.value)
    await ClockCycles(dut.clk, 3000)             # the memory, the expanders, and then it waits
    assert int(dut.flash.words.value) == base, "debug mode must start halted"
    m = Model(pc_bits=16); h = ChipHost(rom, 0); checks = 1

    async def view(sel):
        dut.ui_in.value = 0x08 | sel
        await ClockCycles(dut.clk, 4)
        return int(dut.uo_out.value)

    for i in range(150):
        got = [await view(s) for s in range(8)]
        want = [(h.out[1] << 4) | h.out[0], m.pc & 0xFF, m.pc >> 8, (m.a << 4) | (m.z << 3) | (m.c << 2) | (m.pend << 1) | 1,
                m.port, m.port2, None, (h.mem[m.port] << 4) | h.sp]
        for s in range(8):
            if want[s] is not None:
                assert got[s] == want[s], "step %d view %d: %02x, model %02x" % (i, s, got[s], want[s])
                checks += 1
        # IN 0 and IN 1 read ui_in, which is the debug port: 8 (halt) with the step bit set
        h.ui = 0x18
        words = int(dut.flash.words.value)
        dut.ui_in.value = 0x18                   # step
        await ClockCycles(dut.clk, 400)
        assert int(dut.flash.words.value) == words + 1, "step %d ran %d words" % (i, int(dut.flash.words.value) - words)
        pend = m.pend; ui_w = h.present(m); m.step(ui_w); h.took(ui_w, pend, m)
        if not pend: assert await view(6) == ui_w, "step %d: the instruction view" % i
        checks += 2
    words = int(dut.flash.words.value)
    dut.ui_in.value = 0x00                       # run
    await ClockCycles(dut.clk, 2000)
    assert int(dut.flash.words.value) > words + 15, "it must run when the halt is released"
    dut.ui_in.value = 0x08
    await ClockCycles(dut.clk, 400)
    words = int(dut.flash.words.value)
    await ClockCycles(dut.clk, 1000)
    assert int(dut.flash.words.value) == words, "it must stop when halted"
    assert await view(3) & 1 == 1
    dut._log.info("%d checks, 0 failures" % (checks + 3))


@cocotb.test()
async def test_debug_timer(dut):
    """The timer stands still while debug mode has the program halted."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    write_roms([pad(assemble("loop: IN 9\n OUT 0\n BR loop\n"))])
    dut.rst_n.value = 0; dut.flash.sel.value = -1; dut.ui_in.value = 0xA8; dut.exp_in.value = 0
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    # halted before the first word, about 1800 clocks after the reset: IN 9 (a count every 4096) is still 0.
    # Wait long enough for it to be 4 if the timer ran, then step IN 9 and OUT 0.
    await ClockCycles(dut.clk, 4 * 4096)
    for _ in range(2):
        dut.ui_in.value = 0x18
        await ClockCycles(dut.clk, 400)
        dut.ui_in.value = 0x08
        await ClockCycles(dut.clk, 8)
    assert int(dut.uo_out.value) == 0, "the timer ran while the program was halted: IN 9 = %d" % (int(dut.uo_out.value) & 15)
    # let it run: now it counts
    dut.ui_in.value = 0x00
    await ClockCycles(dut.clk, 3 * 4096)
    v = int(dut.uo_out.value) & 15
    assert 2 <= v <= 3, "IN 9 after 3 * 4096 clocks of running: %d" % v
    dut._log.info("2 checks, 0 failures")


@cocotb.test()
async def test_timer(dut):
    """The timer: OUT 9 clears it; IN 9, IN 10 and IN 11 count every 4096, 65536 and 1048576 clocks."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    rom = pad(assemble("OUT 9\n loop: IN 9\n OUT 0\n IN 10\n OUT 1\n IN 11\n OUT 2\n BR loop\n"))
    write_roms([rom])
    dut.rst_n.value = 0; dut.flash.sel.value = -1; dut.ui_in.value = 0; dut.exp_in.value = 0
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst_n.value = 1
    STEP = 128; clocks = 0; last = (0, 0, 0); changes = ([], [], [])
    while clocks < (1 << 20) + 12000:
        await ClockCycles(dut.clk, STEP); clocks += STEP
        v = int(dut.uo_out.value)
        now = (v & 15, v >> 4, (int(dut.expa.latch.value) >> 4) & 15)
        for port in range(3):
            if now[port] != last[port]: changes[port].append((clocks, now[port]))
        last = now
    # the first count of IN 9 is 4096 clocks after the OUT 9, which is the first word after the set-up (1024 clocks
    # for the memory, about 750 for the expanders); without the OUT 9 it would be 4096 clocks after the reset
    t0 = changes[0][0][0] - 4096
    assert 1700 < t0 < 3000, "the timer was cleared at clock %d?" % t0
    checks = 1
    for port, period, least in ((0, 4096, 250), (1, 65536, 15), (2, 1 << 20, 1)):
        assert len(changes[port]) >= least, "IN %d changed %d times" % (9 + port, len(changes[port]))
        for clk_at, val in changes[port]:
            k = (clk_at - t0 + 600) // period
            assert val == k & 15 and abs(clk_at - (t0 + k * period)) < 1200, "IN %d was %d at clock %d (cleared at %d)" % (9 + port, val, clk_at, t0)
            checks += 1
    dut._log.info("%d checks, 0 failures" % checks)


# ---- the Pmod FPGA's I/O (pmod/pmod_io.v) in place of the models ----------------------------------
async def link_bits(dut, bits):
    """host -> link, HDAT changing while HCLK is low"""
    for b in bits:
        dut.hdat.value = b; await ClockCycles(dut.clk, 4)
        dut.hclk.value = 1; await ClockCycles(dut.clk, 4)
        dut.hclk.value = 0; await ClockCycles(dut.clk, 4)


async def link_start(dut, read, reg):
    dut.hclk.value = 1; dut.hdat.value = 1; await ClockCycles(dut.clk, 4)
    dut.hdat.value = 0; await ClockCycles(dut.clk, 4)
    dut.hclk.value = 0; await ClockCycles(dut.clk, 4)
    await link_bits(dut, [read, 0, 0, 0] + [(reg >> i) & 1 for i in (3, 2, 1, 0)])


async def link_stop(dut):
    dut.hdat.value = 0; await ClockCycles(dut.clk, 4)
    dut.hclk.value = 1; await ClockCycles(dut.clk, 4)
    dut.hdat.value = 1; await ClockCycles(dut.clk, 4)


async def link_write(dut, reg, v):
    await link_start(dut, 0, reg)
    await link_bits(dut, [(v >> i) & 1 for i in range(31, -1, -1)])
    await link_stop(dut)


async def link_read(dut, reg):
    await link_start(dut, 1, reg)
    await link_bits(dut, [1])                    # the turn-round clock, the wire let go
    v = 0
    for i in range(32):
        dut.hclk.value = 1; await ClockCycles(dut.clk, 4)
        assert int(dut.pmod_hdat_oe.value) == 1, "the link does not drive bit %d of a read" % i
        v = (v << 1) | int(dut.hdat_wire.value)
        dut.hclk.value = 0; await ClockCycles(dut.clk, 4)
    assert int(dut.pmod_hdat_oe.value) == 0, "the link still drives after a read"
    await link_stop(dut)
    return v


@cocotb.test()
async def test_pmod(dut):
    """pmod_io: IN 4..8 -> OUT 4..8 through its two expanders, the pins read and written by the host's link."""
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    dut.ena.value = 1
    rom = pad(assemble("loop:" + "".join(" IN %d\n OUT %d\n" % (p, p) for p in range(4, 9)) + " BR loop\n"))
    write_roms([rom, pad(assemble(KEYS_ASM))])
    dut.rst_n.value = 0; dut.flash.sel.value = -1; dut.ui_in.value = 0; dut.exp_in.value = 0; dut.use_pmod.value = 1
    await ClockCycles(dut.clk, 1)
    dut.flash.sel.value = 0
    await ClockCycles(dut.clk, 3)
    checks = 0
    assert await link_read(dut, 15) == 0x73010002; checks += 1
    await link_write(dut, 2, 0xFFFFFFFF)         # bits 3..0 are not there
    assert await link_read(dut, 2) == 0xFFFFFFF0; checks += 1
    await link_write(dut, 2, 0)
    # (the expanders have no reset, like the part: they are still set up from the tests before)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 3000)             # the memory and the set-up
    assert await link_read(dut, 1) == 0xFFFFFFF0, "A's ports are not all outputs"
    assert await link_read(dut, 3) == 0 and await link_read(dut, 4) == 0xFFFFFFF0, "B's ports are not all inputs with pull-ups"
    checks += 3
    rnd = random.Random(7)
    for v in [0xFFFFF, 0, 0x5A5A5, 0xA5A5A, 1, 1 << 19] + [rnd.randrange(1 << 20) for _ in range(10)]:
        await link_write(dut, 2, (v << 12) | 0xFF0)                  # (P4..P11 are the keyboard: the 1s go nowhere)
        for _ in range(40): await ValueChange(dut.flash.words)       # more than twice round the loop
        got = await link_read(dut, 0)
        assert got == v << 12, "pins of B %05x -> pins of A %05x" % (v, got >> 12)
        checks += 1

    # ---- the keyboard: the host presses keys (register 6), the program shows them ----
    async def press(k, hold=200):
        await link_write(dut, 6, 1 << k); await ClockCycles(dut.clk, hold)       # (a scan is 64 clocks here)
        await link_write(dut, 6, 0); await ClockCycles(dut.clk, hold)
    dut.rst_n.value = 0; dut.flash.sel.value = 1
    await link_write(dut, 8, 0)
    assert await link_read(dut, 8) == 0, "the queue is not empty"
    # a key down for less than two scans is not a key
    dut.pmod.keys.value = 1 << 9; await ClockCycles(dut.clk, 40); dut.pmod.keys.value = 0; await ClockCycles(dut.clk, 300)
    assert await link_read(dut, 8) == 0 and await link_read(dut, 7) == 0, "a glitch was taken for a key"; checks += 1
    order = [0, 13, 20, 24]                      # the queue holds four
    for n, k in enumerate(order):
        await link_write(dut, 6, 1 << k); await ClockCycles(dut.clk, 200)
        assert await link_read(dut, 7) == 1 << k, "key %d is not down" % k
        await link_write(dut, 6, 0); await ClockCycles(dut.clk, 200)
        assert await link_read(dut, 7) == 0, "key %d is still down" % k
        assert await link_read(dut, 8) == ((n + 1) << 12) | 0x100 | KEYMAP[order[0]], "the queue after %d keys" % (n + 1)
        checks += 3
    await press(5)                               # a fifth
    assert await link_read(dut, 8) == 0x14100 | KEYMAP[order[0]], "a key too many: the queue is not full with one lost"; checks += 1
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 3000)
    for _ in range(300): await ValueChange(dut.flash.words)
    want = sum(((KEYMAP[k] >> 4) | ((KEYMAP[k] & 15) << 4)) << (8 * i) for i, k in enumerate(order[:3])) << 4
    got = await link_read(dut, 0)
    assert got & 0x0FFFFFF0 == want, "the first three keys on OUT 2..7: %08x, expected %08x" % (got, want); checks += 1
    k = order[-1]
    assert int(dut.uo_out.value) == ((KEYMAP[k] & 15) << 4) | (KEYMAP[k] >> 4), "the last key on the pins: %02x" % int(dut.uo_out.value)
    assert await link_read(dut, 8) == 0x10000, "the queue is not empty after the program read it"; checks += 2
    for k in range(32):                          # every key, the program taking them as they come
        await press(k, 150)
        for _ in range(12): await ValueChange(dut.flash.words)
        assert int(dut.uo_out.value) == ((KEYMAP[k] & 15) << 4) | (KEYMAP[k] >> 4), "key %d on the pins: %02x" % (k, int(dut.uo_out.value))
        checks += 1
    # two keys in one column go down in the same scan: both are queued
    dut.rst_n.value = 0
    await link_write(dut, 8, 0)
    await link_write(dut, 6, (1 << 4) | (1 << 6)); await ClockCycles(dut.clk, 200)
    assert await link_read(dut, 8) >> 12 == 2 and await link_read(dut, 7) == (1 << 4) | (1 << 6), "two keys of a column"; checks += 1
    await link_write(dut, 6, 0); await link_write(dut, 8, 0)
    dut.use_pmod.value = 0
    dut._log.info("%d checks, 0 failures (and %d of the expanders against the models in all the tests)" % (checks, int(dut.emu_checks.value)))
