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
| `pmod_keyboard.v` | a 4 by 8 key matrix scanned and debounced, with a queue of 8 keys |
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
| 7 | CS of expander B | IN 4..8 are its P12..P31; IN 2 and IN 3 are the keyboard |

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
| 2 | read, write | the levels on the pins of expander B (bits 11..4 are not used: the keyboard) |
| 3 | read | the pins expander B drives: none |
| 4 | read | the pins of expander B with their pull-up on: all |
| 6 | read, write | keys held down by the host, key k in bit k |
| 7 | read | the keys that are down, debounced |
| 8 | read | the queue: bits 3..0 the value and 7..4 the kind of the key at its head, bit 8 it is there, bits 15..12 how many keys, bit 16 a key was lost |
| 8 | write | empties the queue |
| 15 | read | 73010002h |

## The keyboard

The first two input ports are the keyboard, read the way the MicroCPU's calculator reads its
keypad:

| port | |
|---|---|
| `IN 2` | the kind of the key that is waiting: 0 none, 1 a digit, 2 an operator, 3 a command, 4 a hexadecimal digit A..F, 5 a function key |
| `IN 3` | its value: the digit; `+ − × ÷` = 1..4; `= C . ± √ %` = 1..6; A..F = 10..15; F1..F6 = 1..6. Reading it takes the key |

    wait:   IN  2
            JZ  wait        ; no key yet
            ST  R2          ; its kind
            IN  3           ; its value: the key is taken

The matrix is 8 columns by 4 rows, 12 pins. One column at a time is driven low and a key that is
down pulls its row (with a pull-up) low:

| | col 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| row 0 | 7 | 8 | 9 | ÷ | C | A | B | C |
| row 1 | 4 | 5 | 6 | × | ± | D | E | F |
| row 2 | 1 | 2 | 3 | − | √ | F1 | F2 | F3 |
| row 3 | 0 | . | = | + | % | F4 | F5 | F6 |

The whole matrix is scanned every 8 ms; a key is down, or up, when two scans in a row say so.
Keys are queued as they go down, eight of them, so none is lost while the program is busy; a
ninth is dropped. Every key is followed on its own, but without a diode per key three keys down
at the corners of a rectangle show a fourth.

There is no matrix on the FPGA breakout: the host presses the keys through register 6.

## On the Tiny Tapeout FPGA breakout

Until there is a Pmod with its own FPGA, `fpga/tt_fpga_top_pmod.v` puts `pmod_io` in the
breakout's FPGA beside the MicroComputer, joined by the Pmod's signals inside it. The flash stays
on a QSPI Pmod, and the link comes out on the two pins the MicroComputer no longer needs
outside: `uio[4]` is `HDAT` and `uio[5]` is `HCLK`, for the demo board's RP2350. The link runs
from the FPGA's own 12 MHz oscillator.

    make -C fpga pmod upload
    python3 host/board_test.py --pmod

The test's `expanders` step runs a loop of IN 4..8 to OUT 4..8, writes the pins of expander B
through the link and reads them back on the pins of expander A. Its `keyboard` step presses
every key through the link and reads what a program shows of it.

## Tests

- `test/tb.v` has two `max7301_emu` listening beside the bench's models of the MAX7301 in every
  test: `DOUT` is compared at every clock of a frame, the registers and the pins after each one.
- `test_pmod` in `test/test.py` puts `pmod_io` in the models' place and uses the link: the ports,
  then the keyboard (every key, a glitch, a full queue, two keys of one column).
- `iverilog -o tb_emu tb_emu.v max7301_emu.v && vvp tb_emu`
