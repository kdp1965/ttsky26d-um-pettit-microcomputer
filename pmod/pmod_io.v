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
//
// The host's registers, port p in bit p (bits 3..0 are 0):
//   0  read        the pins of A that are driven high
//   1  read        the pins A drives (its ports set as outputs, not in shutdown)
//   2  read/write  the levels on the pins of B (0 after power-up)
//   3  read        the pins B drives
//   4  read        the pins of B with their pull-up on
//   5  read/write  the levels on the pins of A where it does not drive (0 after power-up)
//   15 read        73010001h
//
// The expanders' registers are clocked by their selects and the host's by
// clk: a read through the link while a frame ends may catch a port half way.

`default_nettype none

module pmod_io (
    input  wire clk,              // for the link only
    // the Pmod
    input  wire sck,
    input  wire mosi,
    input  wire csn_a,
    input  wire csn_b,
    output wire dout_b,
    // the link
    input  wire hclk,
    input  wire hdat_i,
    output wire hdat_o,
    output wire hdat_oe
);
  wire [31:4] a_out, a_oe, a_pu, b_out, b_oe, b_pu;
  wire        dout_a;             // not connected on the Pmod
  reg  [31:4] a_pins, b_pins;     // what the host put on the pins

  initial begin
    a_pins = 28'd0;
    b_pins = 28'd0;
  end

  max7301_emu u_a (
      .csn(csn_a), .sck(sck), .din(mosi), .dout(dout_a),
      .pin_in((a_oe & a_out) | (~a_oe & a_pins)), .pin_out(a_out), .pin_oe(a_oe), .pin_pu(a_pu)
  );

  max7301_emu u_b (
      .csn(csn_b), .sck(sck), .din(mosi), .dout(dout_b),
      .pin_in((b_oe & b_out) | (~b_oe & b_pins)), .pin_out(b_out), .pin_oe(b_oe), .pin_pu(b_pu)
  );

  wire [ 3:0] addr;
  wire        wr;
  wire [31:0] wdata;
  reg  [31:0] rdata;

  always @* begin
    case (addr)
      4'd0:    rdata = {a_out & a_oe, 4'd0};
      4'd1:    rdata = {a_oe, 4'd0};
      4'd2:    rdata = {b_pins, 4'd0};
      4'd3:    rdata = {b_oe, 4'd0};
      4'd4:    rdata = {b_pu, 4'd0};
      4'd5:    rdata = {a_pins, 4'd0};
      4'd15:   rdata = 32'h73010001;
      default: rdata = 32'd0;
    endcase
  end

  always @(posedge clk)
    if (wr) begin
      if (addr == 4'd2)
        b_pins <= wdata[31:4];
      if (addr == 4'd5)
        a_pins <= wdata[31:4];
    end

  pmod_host_link u_link (
      .clk(clk), .hclk(hclk), .hdat_i(hdat_i), .hdat_o(hdat_o), .hdat_oe(hdat_oe),
      .addr(addr), .wr(wr), .wdata(wdata), .rdata(rdata)
  );
endmodule
