# SPDX-FileCopyrightText: © 2026 Ken Pettit
# SPDX-License-Identifier: Apache-2.0
"""The MicroComputer's host logic as a model, to go with microcpu.py's Model(pc_bits=16):

    m = Model(pc_bits=16); h = ChipHost(rom, ui)
    pend = m.pend; w = h.present(m); m.step(w); h.took(w, pend, m)      # one word

The timer (IN 9..11, OUT 9) is not modelled: IN 9..14 read 0."""


class ChipHost:
    """What the chip does for the core: the memory, the 8-entry stack that wraps, IN 0 and 1, OUT 0 and 1 on
    the pins, IN 2..8 and OUT 2..8 on the expanders (xin: the 28 pins of the input one)."""

    def __init__(self, rom, ui, xin=0):
        self.rom = rom; self.mem = [0] * 256; self.out = [0] * 9; self.ui = ui; self.xin = xin
        self.stk = [0] * 8; self.sp = 0; self.last = 0

    def present(self, m):
        w = self.rom[m.pc]
        if m.pend:
            if self.last == 0xF6: self.sp = (self.sp - 1) & 7; return self.stk[self.sp]
            if self.last == 0xF7: return (m.pc & 0xF000) | (m.a << 8) | m.port
            return w
        w &= 0xFF
        if w >> 4 == 0xE:
            p = w & 15
            w = 0xE0 | (self.mem[m.port] if p == 15 else self.ui & 15 if p == 0 else self.ui >> 4 if p == 1 else
                        (self.xin >> (4 * (p - 2))) & 15 if p <= 8 else 0)
        if w == 0xF5: self.stk[self.sp] = (m.pc + 2) & 0xFFFF; self.sp = (self.sp + 1) & 7
        self.last = w
        return w

    def took(self, ui, pend, m):
        if not pend and ui >> 4 == 9 and ui & 15 >= 4:
            n = ui & 15
            if n == 15: self.mem[m.port] = m.a
            elif n == 14: self.mem[m.port2] = m.a
            elif n <= 12: self.out[n - 4] = m.a


def run_to_halt(rom, ui=0, xin=0, limit=1000000):
    """Run from reset until a branch to itself.  -> (words, the model, the host model)"""
    from microcpu import Model
    m = Model(pc_bits=16); h = ChipHost(rom, ui, xin)
    for count in range(1, limit + 1):
        pc, pend = m.pc, m.pend
        w = h.present(m); m.step(w); h.took(w, pend, m)
        if not pend and m.pc == pc: return count, m, h
    raise RuntimeError("no halt in %d words" % limit)


# The Pmod FPGA's keyboard (pmod/pmod_keyboard.v): a program that shows keys, and the matrix
KEYS_ASM = "".join("k%d: IN 2\n JZ k%d\n OUT %d\n IN 3\n OUT %d\n" % (i, i, 2 + 2 * i, 3 + 2 * i) for i in range(3)) + \
    "k3: IN 2\n JZ k3\n OUT 0\n IN 3\n OUT 1\n JMP k3\n"       # three keys to OUT 2..7, the rest to the pins
KEYMAP = [0x17, 0x14, 0x11, 0x10, 0x18, 0x15, 0x12, 0x33, 0x19, 0x16, 0x13, 0x31, 0x24, 0x23, 0x22, 0x21,
          0x32, 0x34, 0x52, 0x54, 0x35, 0x51, 0x53, 0x55, 0x4A, 0x4C, 0x4E, 0x56, 0x4B, 0x4D, 0x4F, 0x57]      # kind, value of key 4 x column + row
