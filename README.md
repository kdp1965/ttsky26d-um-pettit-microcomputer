![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg)

# MicroComputer

A complete 4-bit computer in a Tiny Tapeout sky130 2x2 tile: the bit-serial
[MicroCPU](https://github.com/kdp1965/ttsky26e-um-pettit-microcpu) core, which in its micro tile
needs a host for everything but the arithmetic, together with that host: the program fetched
from an SPI flash, 256 nibbles of memory, an 8-level call stack, input and output ports on
the pins, and 56 more on two SPI port expanders.

- [Read the documentation for the project](docs/info.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/block_diagram_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/block_diagram.png">
  <img alt="Block diagram" src="docs/block_diagram.png" width="720">
</picture>

## In short

| | |
|---|---|
| CPU | 4-bit accumulator, R0 to R3, C and Z, a 16-bit PC, 35 instructions; an instruction is one bit per clock |
| Program | 65536 words in an SPI flash on `uio` (QSPI Pmod pinout), read with command `03h` |
| Memory | 256 nibbles of latches, cleared by a reset |
| Stack | 8 return addresses |
| Ports | `IN 0`, `IN 1` = `ui_in`; `OUT 0`, `OUT 1` = `uo_out`; `IN 2`..`8` and `OUT 2`..`8` = 28 inputs and 28 outputs on two MAX7301 expanders |
| Timer | a 24-bit clock counter: `IN 9`..`11` read it, `OUT 9` clears it |
| Debug | a mode that makes `ui_in` / `uo_out` a debug port: halt, single step, and PC, A, R0..R3, flags, the instruction and memory on the outputs |
| Speed | 39 clocks a word in sequence, 105 after a jump: 95,000 to 256,000 words a second at 10 MHz |

## Files

| | |
|---|---|
| `src/microcpu_core.v` | the core: the micro tile's logic with a clock enable, a full reset and a 16-bit PC |
| `src/tt_um_pettit_microcomputer.v` | the flash reader, the memory, the stack and the ports |
| `tools/microcpu.py` | the assembler and the reference model |
| `tools/mkflash.py` | a program to a flash image |
| `examples/blink.asm` | a counter on the outputs |
| `test/` | the cocotb bench: the MicroCPU's test programs and 60 random ROMs, at RTL and gate level |
| `harden/` | a local LibreLane harden: `make harden TAG=t1` |
| `local_build/` | the GDS, LEF and netlist of the local harden, which the gds workflow publishes |

## Tests

`cd test && make` (RTL) or `make GATES=yes` with the hardened netlist in
`test/gate_level_netlist.v`. Every word the chip reads from the flash is checked against the
model: its address, the output pins, and at RTL every register and flag.

## What is Tiny Tapeout?

Tiny Tapeout is an educational project that makes it easier and cheaper than ever to get
digital and analog designs manufactured on a real chip. To learn more, visit
https://tinytapeout.com.
