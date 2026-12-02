// SPDX-FileCopyrightText: © 2026 Ken Pettit
// SPDX-License-Identifier: Apache-2.0
//
// A MAX7301 (the 28-port one, P4..P31) for an FPGA: the part's SPI protocol
// and the registers a program uses, with the ports as three buses for the
// FPGA's pins (or for whatever takes their place).
//
// As in the part there is no clock but SCLK:
//   - DIN is shifted in on the rising edge of SCLK while CS is low;
//   - the frame (the last 16 bits) is executed when CS rises;
//   - DOUT changes on the falling edge of SCLK and is the bit that was in the
//     shift register 15.5 clocks before; a read puts the register in D7..D0,
//     so its data comes out in the second 8 bits of the next frame;
//   - DOUT is never high impedance.
//
// Registers (the address is D14..D8 of the frame, D15 = 1 reads):
//   0x00         no-op
//   0x04         configuration: D0 = 1 normal operation, 0 shutdown (the state
//                after power-up); D7 (transition detection) is kept and read
//                back but does nothing here
//   0x09..0x0F   port configuration, 2 bits a port, P4 in D1..D0 of 0x09:
//                01 output, 10 input, 11 input with pull-up (10 after power-up)
//   0x20..0x3F   one port, in D0 (P0..P3 do not exist: they read 0)
//   0x40..0x5F   8 ports, the one in the address in D0 (ports above P31 read 0)
// In shutdown every port is an input and the pull-ups are off.  A read of a
// port gives the output latch if it is an output and the pin if not.
//
// Not here: the transition detection (mask register 0x06, the INT output).
//
// Every flip-flop starts at 0 (an iCE40's power-up state), so the port
// configuration is kept exclusive-ored with its power-up value.
//
// The pins are sampled by the rising edge of CS without a synchronizer, as
// the part's own input latch is.
//
// MODE leaves out what a board with fixed directions does not need:
//   0  the whole part
//   1  outputs only: the ports are outputs from the moment the configuration
//      register takes the part out of shutdown.  No port configuration, no
//      reads: DOUT is 0.
//   2  inputs only, with pull-ups: no configuration and no latches; writes do
//      nothing.  A read gives the pins (and 0 for every other register); the
//      first 8 bits of DOUT are 0 instead of the echo.

`default_nettype none

module max7301_emu #(
    parameter MODE = 0
) (
    input  wire        csn,       // chip select, active low
    input  wire        sck,
    input  wire        din,
    output reg         dout,
    input  wire [31:4] pin_in,    // the level on each pin
    output wire [31:4] pin_out,   // the output latches
    output wire [31:4] pin_oe,    // 1: the port drives its pin
    output wire [31:4] pin_pu,    // 1: the pull-up is on
    output wire        f_read,    // the frame, for whoever acts on a read: valid
    output wire [ 6:0] f_addr     //   at the rising edge of CS
);
  reg  [15:0] sr;                 // the frame as it comes in
  reg  [15:0] hold;               // what the next frame shifts out
  reg  [ 3:0] cnt;                // rising edges of SCLK in this frame, modulo 16
  reg         run;                // configuration D0
  reg         tdet;               // configuration D7
  reg  [55:0] cfgx;               // the port configuration ^ 10 for every port
  reg  [31:4] latch;

  initial begin
    sr    = 16'd0;
    hold  = 16'd0;
    cnt   = 4'd0;
    run   = 1'b0;
    tdet  = 1'b0;
    cfgx  = 56'd0;
    latch = 28'd0;
    dout  = 1'b0;
  end

  wire [55:0] cfg = (MODE == 1) ? {28{2'b01}} : (MODE == 2) ? {28{2'b11}} : cfgx ^ {28{2'b10}};
  wire        on = (MODE == 2) ? 1'b1 : run;

  genvar g;
  generate
    for (g = 4; g < 32; g = g + 1) begin : g_port
      assign pin_oe[g] = on & (cfg[2*(g-4)+:2] == 2'b01);
      assign pin_pu[g] = on & (cfg[2*(g-4)+:2] == 2'b11);
    end
  endgenerate
  assign pin_out = latch;

  // what a read of each port gives, P0 in bit 0, with room for 8 from P31
  wire [39:0] level = {8'd0, (pin_oe & latch) | (~pin_oe & pin_in), 4'd0};

  // ---- the shift register and the bit counter: SCLK ----------------------
  always @(posedge sck)
    if (!csn)
      sr <= {sr[14:0], din};

  always @(posedge sck or posedge csn)
    if (csn)
      cnt <= 4'd0;
    else
      cnt <= cnt + 4'd1;

  // After the rising edge n of a frame the part's DOUT is bit 15 - n of what
  // CS loaded, and after the 16th it is the first bit of this frame.
  always @(negedge sck)
    if (!csn && MODE != 1)
      dout <= (cnt == 4'd0) ? (MODE == 0 && sr[15]) : hold[4'd15-cnt];

  // ---- the frame is executed: the rising edge of CS -----------------------
  wire [6:0] a = sr[14:8];
  assign f_read = sr[15];
  assign f_addr = a;
  wire       a_conf = (a == 7'h04);
  wire       a_cfg = (a >= 7'h09) && (a <= 7'h0F);
  wire       a_one = (a[6:5] == 2'b01);       // 0x20..0x3F
  wire       a_eight = (a[6:5] == 2'b10);     // 0x40..0x5F
  wire [2:0] cfg_n = a[2:0] - 3'd1;           // 0x09 -> 0 .. 0x0F -> 6

  wire [4:0] port = a[4:0];                  // the (first) port of 0x20..0x5F

  // a read: the register, or the ports from `port` up
  wire [39:0] level_sh = level >> port;
  reg  [ 7:0] rd;
  always @* begin
    rd = 8'h00;
    if (a_conf && MODE == 0)
      rd = {tdet, 6'd0, run};
    else if (a_cfg && MODE == 0)
      rd = cfg[8*cfg_n+:8];
    else if (a_one)
      rd = {7'd0, level_sh[0]};
    else if (a_eight)
      rd = level_sh[7:0];
  end

  // a write to ports: which latches, and the data lined up with them
  wire [39:0] w_mask = (a_eight ? 40'hFF : a_one ? 40'h01 : 40'h00) << port;
  wire [39:0] w_data = {32'd0, sr[7:0]} << port;

  always @(posedge csn) begin
    if (MODE == 0)
      hold <= sr;
    if (sr[15]) begin
      if (MODE != 1)
        hold[7:0] <= rd;
    end else begin
      if (MODE == 2)
        hold[7:0] <= 8'h00;                   // (the part echoes a write's data)
      if (a_conf && MODE != 2)
        run <= sr[0];
      if (a_conf && MODE == 0)
        tdet <= sr[7];
      if (a_cfg && MODE == 0)
        cfgx[8*cfg_n+:8] <= sr[7:0] ^ 8'hAA;
      if (MODE != 2)
        latch <= (latch & ~w_mask[31:4]) | (w_data[31:4] & w_mask[31:4]);
    end
  end
endmodule
