## How it works

![](block_diagram.png)

MicroComputer is a complete 4-bit computer. Its processor is the MicroCPU, the bit-serial CPU of
the micro tile `tt_um_pettit_microcpu`, which leaves its program, its memory, its ports and its
return addresses to a host outside the chip. Here that host is on the chip too:

| | |
|---|---|
| Program | 65536 words in an SPI flash on the bidirectional pins (the Tiny Tapeout QSPI Pmod) |
| Memory  | 256 nibbles, addressed by R1:R0 (`LDM`, `STM`) and by R3:R2 (`STN`). A reset clears it |
| Stack   | 8 return addresses for `CALL` and `RET`; a ninth call overwrites the oldest |
| Inputs  | `IN 0` reads `ui_in[3:0]`, `IN 1` reads `ui_in[7:4]`; ports 2 to 14 read 0 |
| Outputs | `OUT 0` writes `uo_out[3:0]`, `OUT 1` writes `uo_out[7:4]`; ports 2 to 9 do nothing |

The CPU has a 4-bit accumulator A, four 4-bit registers R0 to R3, a carry flag C, a zero flag
Z and a program counter, which is 16 bits here (12 in the micro tile). An instruction is 8 bits, a 4-bit opcode and a 4-bit operand,
and the core works through it one bit per clock in four clocks.

### A word

For every word of the program the chip

1. reads two bytes at flash address 2 x PC (SCK is the clock divided by two). The first byte
   is the high one: an instruction is the low 8 bits of the word, and the word after a jump is
   a 16-bit address. The flash stays selected, so while the program runs straight on this is
   only the 16 bits; after a branch or jump that is taken the chip starts a new read, with the
   command `03h` and a 24-bit address;
2. gives the core the instruction and four clocks. For `IN` and `LDM` the operand is replaced by
   the port or the memory nibble; after `RET` the address comes from the stack, and after `JPX`
   it is A:R1:R0 in the 4096 words the `JPX` is in;
3. for `OUT` sets the output pins, and for `STM` and `STN` writes the memory (four more clocks).

A word takes 39 clocks when it follows the one before and 105 after a jump: between 95,000
and 256,000 words a second with a 10 MHz clock.

After a reset the chip first clears the memory (1024 clocks) and then starts at address 0 with
every register and flag cleared.

### Instructions

| Opcode | n      | Instruction | Operation                    | Flags |
|--------|--------|-------------|------------------------------|-------|
| 0      | n      | LDI n       | A = n                        | Z     |
| 1      | n      | ADI n       | A = A + n                    | Z C   |
| 2      | n      | ANI n       | A = A & n                    | Z     |
| 3      | n      | ORI n       | A = A \| n                   | Z     |
| 4      | n      | XRI n       | A = A ^ n                    | Z     |
| 5      | n      | CPI n       | compare A with n             | Z C   |
| 6      | 00rr   | ADD r       | A = A + r                    | Z C   |
| 6      | 01rr   | ADC r       | A = A + r + C                | Z C   |
| 6      | 10rr   | SUB r       | A = A - r                    | Z C   |
| 6      | 11rr   | SBC r       | A = A - r - (not C)          | Z C   |
| 7      | 00rr   | AND r       | A = A & r                    | Z     |
| 7      | 01rr   | OR r        | A = A \| r                   | Z     |
| 7      | 10rr   | XOR r       | A = A ^ r                    | Z     |
| 7      | 11rr   | CMP r       | compare A with r             | Z C   |
| 8      | 00rr   | LD r        | A = r                        | Z     |
| 8      | 01rr   | ST r        | r = A                        |       |
| 8      | 10rr   | INC r       | r = r + 1                    | Z     |
| 8      | 11rr   | DEC r       | r = r - 1                    | Z     |
| 9      | 0000   | SHR         | A = A >> 1                   | Z C   |
| 9      | 0001   | RRC         | A = A >> 1, C into bit 3     | Z C   |
| 9      | 0010   | SHL         | A = A << 1                   | Z C   |
| 9      | 0011   | RLC         | A = A << 1, C into bit 0     | Z C   |
| 9      | 4 + p  | OUT p       | output port p = A (p = 0, 1)  |     |
| 9      | 1110   | STN         | memory[R3:R2] = A            |       |
| 9      | 1111   | STM         | memory[R1:R0] = A            |       |
| A      | n      | BR n        | PC[3:0] = n                  |       |
| B      | n      | BZ n        | the same if Z is set         |       |
| C      | n      | BNZ n       | the same if Z is clear       |       |
| D      | n      | BC n        | the same if C is set         |       |
| E      | p      | IN p        | A = input port p (p = 0, 1; the others read 0) | Z   |
| E      | 1111   | LDM         | A = memory[R1:R0]            | Z     |
| F      | 0 to 4 | JMP, JZ, JNZ, JC, JNC | PC = the next word, on a condition |  |
| F      | 0101   | CALL        | the same, and the return address is kept on the stack |  |
| F      | 0110   | RET         | PC = the address kept last |  |
| F      | 0111   | JPX         | PC[11:0] = A:R1:R0           |       |

C is the carry out of an addition and the bit shifted out by a shift. After a subtraction or
a compare it is set when there was no borrow, so `CPI n` then `BC` branches when A >= n.

The branches BR, BZ, BNZ and BC go to word `n` of the 16-word page they are in; a branch to
itself is a halt. The jumps are two words, the second the 16-bit address, and reach anywhere.

`tools/microcpu.py` in the repository is the assembler and a reference model of the CPU, and
`tools/mkflash.py prog.asm prog.bin` makes the flash image of a program.

## How to test

1. Assemble a program: `python3 tools/mkflash.py examples/blink.asm blink.bin`.
2. Write `blink.bin` to the flash of a QSPI Pmod at address 0. While `rst_n` is low the chip
   makes all its bidirectional pins inputs, so the demo board's RP2350 can program the flash
   through them with the project held in reset.
3. Set the clock to 10 MHz and release the reset. `examples/blink.asm` counts on `uo_out[3:0]`,
   about 11 steps a second, and copies `ui_in[3:0]` to `uo_out[7:4]`.

Any clock up to 10 MHz works; the program runs in proportion.

The assembler's `lo()`, `mid()` and `hi()` give the three low nibbles of an address, which is
what `JPX` uses; a program above 4096 words reaches another 4096-word block with `JMP` or `CALL`.

The cocotb bench in `test/` has a model of the flash. It runs the test programs of the MicroCPU
and 60 random ROMs, and checks every word the chip reads (its address is the program counter,
so every branch and jump), the output pins, and in the RTL simulation every register and flag,
against the reference model.

## External hardware

The [QSPI Pmod](https://github.com/mole99/qspi-pmod) (or any SPI flash that has the `03h` read
command) on the bidirectional pins:

| Pin | |
|---|---|
| `uio[0]` | flash CS (output) |
| `uio[1]` | flash MOSI (output) |
| `uio[2]` | flash MISO (input) |
| `uio[3]` | flash SCK (output) |
| `uio[4]`, `uio[5]` | high: the flash's WP and HOLD |
| `uio[6]`, `uio[7]` | high: the selects of the Pmod's two RAMs, which are not used |
