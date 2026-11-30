#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Ken Pettit
# SPDX-License-Identifier: Apache-2.0
"""mkflash.py prog.asm out.bin - assemble a MicroCPU program into the image the MicroComputer reads from
its SPI flash: two bytes a word, the high byte first, from flash address 0.  The rest of the 4096 words are HALTs."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from microcpu import assemble  # noqa: E402


def image(rom):
    rom = rom + [0xA0 | (i & 15) for i in range(len(rom), 4096)]
    return bytes(b for w in rom for b in (w >> 8, w & 0xFF))


if __name__ == "__main__":
    rom = assemble(open(sys.argv[1]).read())
    open(sys.argv[2], "wb").write(image(rom))
    print("%s: %d words, %d bytes" % (sys.argv[2], len(rom), 8192))
