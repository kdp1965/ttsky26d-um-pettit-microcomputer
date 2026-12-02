# The Pmod's I/O in an FPGA

The MicroComputer's Pmod was to have two MAX7301 port expanders on the bidirectional pins beside
the flash. This directory is the same I/O for a small FPGA on that Pmod instead: it speaks the
MAX7301's SPI protocol, so the chip does not know the difference, and what is behind the ports
can later be something other than plain pins (a keyboard scanner, a display driver).

Nothing here depends on the MicroComputer's sources: the only connections are the Pmod's signals.

| file | what |
|---|---|
| `max7301_emu.v` | one MAX7301 (28 ports, P4..P31): the SPI protocol, the configuration, port configuration, single-port and 8-port registers; the ports as `pin_in`, `pin_out`, `pin_oe`, `pin_pu`. Clocked by SCLK and CS only, like the part. No transition detection. `MODE` 1 is the outputs-only half and 2 the inputs-only half, for a board whose directions are fixed. |
| `pmod_host_link.v` | two wires from a host to sixteen 32-bit registers |
| `pmod_io.v` | the two expanders (one outputs only, one inputs only) and the link, the 56 pins being the link's registers |
| `tb_emu.v` | a bench for the expander's registers the MicroComputer does not use |

## The Pmod's signals

| uio | signal | |
|---|---|---|
| 0 | flash CS | not used here |
| 1 | MOSI | shared with the flash |
| 2 | flash MISO | not used here |
| 3 | SCK | shared with the flash |
| 4 | DOUT of expander B | the chip reads IN 2..8 here |
| 6 | CS of expander A | OUT 2..8 are its P4..P31, four ports each |
| 7 | CS of expander B | IN 2..8 are its P4..P31 |

## The host's link

`HCLK` is driven by the host; `HDAT` by the host except while a read's data comes back. Both idle
high. The link samples them with its own clock (three clocks a level are enough), so the host can
be as slow as it likes.

1. Start: `HDAT` falls while `HCLK` is high; then `HCLK` falls.
2. Command, 8 bits, first bit first: 1 for a read, three zeros, the register number. The host
   changes `HDAT` while `HCLK` is low; the link takes it when `HCLK` rises.
3. A write: 32 bits of data, bit 31 first. The register is written with the 32nd.
4. A read: the host lets go of `HDAT` and gives one clock. From that clock's falling edge the link
   drives bit 31, and the next bit after each of the next 32 falling edges; the host reads while
   `HCLK` is high. The link lets go after the 32nd.
5. Stop: `HDAT` rises while `HCLK` is high.

| register | | port p is bit p; bits 3..0 are 0 |
|---|---|---|
| 0 | read | the pins expander A drives high |
| 1 | read | the pins expander A drives: all, once the chip has set it up |
| 2 | read, write | the levels on the pins of expander B |
| 3 | read | the pins expander B drives: none |
| 4 | read | the pins of expander B with their pull-up on: all |
| 15 | read | 73010001h |

## On the Tiny Tapeout FPGA breakout

Until there is a Pmod with its own FPGA, `fpga/tt_fpga_top_pmod.v` puts `pmod_io` in the
breakout's FPGA beside the MicroComputer, joined by the Pmod's signals inside it. The flash stays
on a QSPI Pmod, and the link comes out on the two pins the MicroComputer no longer needs
outside: `uio[4]` is `HDAT` and `uio[5]` is `HCLK`, for the demo board's RP2350. The link runs
from the FPGA's own 12 MHz oscillator.

    make -C fpga pmod upload
    python3 host/board_test.py --pmod

The test's `expanders` step runs a loop of IN 2..8 to OUT 2..8, writes the pins of expander B
through the link and reads them back on the pins of expander A.

## Tests

- `test/tb.v` has two `max7301_emu` listening beside the bench's models of the MAX7301 in every
  test: `DOUT` is compared at every clock of a frame, the registers and the pins after each one.
- `test_pmod` in `test/test.py` puts `pmod_io` in the models' place and uses the link.
- `iverilog -o tb_emu tb_emu.v max7301_emu.v && vvp tb_emu`
