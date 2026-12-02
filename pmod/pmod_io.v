// SPDX-FileCopyrightText: © 2026 Ken Pettit
// SPDX-License-Identifier: Apache-2.0
//
// The I/O side of the MicroComputer's Pmod in an FPGA: the two MAX7301 port
// expanders (max7301_emu) on the flash's SCK and MOSI with their own selects,
// and a two-wire link (pmod_host_link) through which a host reads and writes
// what would be on their 56 pins.  Nothing here knows the MicroComputer: its
// only connections are the Pmod's signals.
//
//   expander A (csn_a, the MicroComputer's uio[6]): OUT 2..8 -> P4..P31
//   expander B (csn_b, uio[7]): IN 2..8 <- P4..P31, its DOUT to uio[4]
// The directions are fixed, so each is the half of a MAX7301 it needs
// (max7301_emu's MODE 1 and 2).
//
// The first eight pins of B are not pins but the keyboard (pmod_keyboard):
//   IN 2 (P4..P7)    the kind of the key that is waiting, 0 if none
//   IN 3 (P8..P11)   its value; reading it (a read of register 48h) takes the key
// The matrix is on kb_col_n and kb_row_n, and beside it there is one the host
// can press the keys of (register 6).
//
// The host's registers, port p in bit p (bits 3..0 are 0):
//   0  read        the pins of A that are driven high
//   1  read        the pins A drives (all of them once it is out of shutdown)
//   2  read/write  the levels on the pins of B (0 after power-up; bits 11..4 are not used)
//   3  read        the pins B drives (none)
//   4  read        the pins of B with their pull-up on (all)
//   6  read/write  keys held down by the host, key k in bit k
//   7  read        the keys that are down, debounced
//   8  read        the queue: bits 3..0 the value and 7..4 the kind of the key at
//                  its head, bit 8 it is there, bits 15..12 how many keys, bit 16 a
//                  key was lost
//   8  write       empties the queue
//   15 read        73010002h
//
// The expanders' registers are clocked by their selects and the host's by
// clk: a read through the link while a frame ends may catch a port half way.

`default_nettype none

module pmod_io #(
    parameter SCAN_DIV = 12000    // clocks a column of the keyboard
) (
    input  wire clk,              // for the link and the keyboard
    // the Pmod
    input  wire sck,
    input  wire mosi,
    input  wire csn_a,
    input  wire csn_b,
    output wire dout_b,
    // the keyboard's matrix
    output wire [7:0] kb_col_n,
    input  wire [3:0] kb_row_n,
    // the link
    input  wire hclk,
    input  wire hdat_i,
    output wire hdat_o,
    output wire hdat_oe
);
  wire [31:4] a_out, a_oe, a_pu, b_out, b_oe, b_pu;
  wire [ 3:0] addr;               // the link
  wire        wr;
  wire [31:0] wdata;
  reg  [31:0] rdata;
  wire        dout_a;             // not connected on the Pmod
  reg  [31:4] b_pins;             // what the host put on the pins of B

  initial begin
    b_pins = 28'd0;
  end

  max7301_emu #(
      .MODE(1)
  ) u_a (
      .csn(csn_a), .sck(sck), .din(mosi), .dout(dout_a),
      .pin_in(28'd0), .pin_out(a_out), .pin_oe(a_oe), .pin_pu(a_pu), .f_read(), .f_addr()
  );

  // ---- the keyboard ------------------------------------------------------------
  reg  [31:0] keys;               // the host's fingers
  wire [31:0] kb_down;
  wire        key_valid, kb_overflow;
  wire [ 3:0] key_kind, key_value, kb_count;
  initial keys = 32'd0;

  wire [ 2:0] kb_col = {|(~kb_col_n & 8'hF0), |(~kb_col_n & 8'hCC), |(~kb_col_n & 8'hAA)};
  wire [ 3:0] keys_col = keys[{kb_col, 2'b00}+:4];

  // The key crosses to the expander's clocks through one flip-flop: key_valid
  // sampled by SCK during the frame, so that it is settled when CS rises and
  // the nibbles are taken whole or not at all.
  reg seen;
  initial seen = 1'b0;
  always @(posedge sck)
    if (!csn_b)
      seen <= key_valid;

  // A read of the value's ports takes the key: a toggle, carried to clk.
  wire       b_read;
  wire [6:0] b_addr;
  reg        took;
  reg  [2:0] took_s;
  initial begin
    took   = 1'b0;
    took_s = 3'd0;
  end
  always @(posedge csn_b)
    if (b_read && b_addr == 7'h48 && seen)
      took <= ~took;
  always @(posedge clk)
    took_s <= {took_s[1:0], took};

  pmod_keyboard #(
      .SCAN_DIV(SCAN_DIV)
  ) u_kb (
      .clk(clk), .col_n(kb_col_n), .row_n(kb_row_n & ~keys_col),
      .take(took_s[2] ^ took_s[1]), .key_valid(key_valid), .key_kind(key_kind), .key_value(key_value),
      .count(kb_count), .overflow(kb_overflow), .clear(wr && addr == 4'd8), .down(kb_down)
  );

  max7301_emu #(
      .MODE(2)
  ) u_b (
      .csn(csn_b), .sck(sck), .din(mosi), .dout(dout_b),
      .pin_in({b_pins[31:12], {4{seen}} & key_value, {4{seen}} & key_kind}),
      .pin_out(b_out), .pin_oe(b_oe), .pin_pu(b_pu), .f_read(b_read), .f_addr(b_addr)
  );


  always @* begin
    case (addr)
      4'd0:    rdata = {a_out & a_oe, 4'd0};
      4'd1:    rdata = {a_oe, 4'd0};
      4'd2:    rdata = {b_pins, 4'd0};
      4'd3:    rdata = {b_oe, 4'd0};
      4'd4:    rdata = {b_pu, 4'd0};
      4'd6:    rdata = keys;
      4'd7:    rdata = kb_down;
      4'd8:    rdata = {15'd0, kb_overflow, kb_count, 3'd0, key_valid, {8{key_valid}} & {key_kind, key_value}};
      4'd15:   rdata = 32'h73010002;
      default: rdata = 32'd0;
    endcase
  end

  always @(posedge clk)
    if (wr) begin
      if (addr == 4'd2)
        b_pins <= wdata[31:4];
      if (addr == 4'd6)
        keys <= wdata;
    end

  pmod_host_link u_link (
      .clk(clk), .hclk(hclk), .hdat_i(hdat_i), .hdat_o(hdat_o), .hdat_oe(hdat_oe),
      .addr(addr), .wr(wr), .wdata(wdata), .rdata(rdata)
  );
endmodule
