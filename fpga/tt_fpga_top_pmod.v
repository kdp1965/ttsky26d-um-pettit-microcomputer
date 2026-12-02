// SPDX-License-Identifier: Apache-2.0
// The MicroComputer and its Pmod's I/O (../pmod/pmod_io.v) in the one FPGA of
// the Tiny Tapeout FPGA breakout, to try the two together before there is a
// Pmod with an FPGA of its own.  The two are joined only by the Pmod's
// signals, inside the FPGA:
//
//   uio[0..3]  the flash on a QSPI Pmod, as on the chip
//   uio[4]     HDAT of the host's link (the MicroComputer's uio[4], the input
//              expander's DOUT, is connected inside)
//   uio[5]     HCLK of the host's link (the MicroComputer drives its uio[5]
//              high: nothing needs it here)
//   uio[6..7]  high: the selects of the QSPI Pmod's RAMs (the expanders'
//              selects stay inside)
//
// The link has its own clock, the FPGA's oscillator at 12 MHz, as the Pmod's
// FPGA would.  uio[4] and uio[5] have pull-ups so that the link sees idle
// wires when the RP2350 lets go of them; they are also the flash's IO2 and
// IO3, which it ignores in SPI mode when its QE bit is set.
`default_nettype none

module tt_fpga_top (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    inout  wire [7:0] uio,
    input  wire       clk,
    input  wire       rst_n
);
  wire [7:0] uio_in;              // the MicroComputer's side
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
  wire [7:0] pin_in;              // the FPGA's pins
  wire [7:0] pin_out;
  wire [7:0] pin_oe;

  SB_IO #(
      .PIN_TYPE(6'b1010_01),
      .PULLUP  (1'b0)
  ) uio_pin[3:0] (
      .PACKAGE_PIN(uio[3:0]),
      .OUTPUT_ENABLE(pin_oe[3:0]),
      .D_OUT_0(pin_out[3:0]),
      .D_IN_0(pin_in[3:0])
  );

  SB_IO #(
      .PIN_TYPE(6'b1010_01),
      .PULLUP  (1'b1)
  ) link_pin[7:4] (
      .PACKAGE_PIN(uio[7:4]),
      .OUTPUT_ENABLE(pin_oe[7:4]),
      .D_OUT_0(pin_out[7:4]),
      .D_IN_0(pin_in[7:4])
  );

  wire osc;                       // 12 MHz
  SB_HFOSC #(
      .CLKHF_DIV("0b10")
  ) u_osc (
      .CLKHFPU(1'b1),
      .CLKHFEN(1'b1),
      .CLKHF  (osc)
  );

  // the Pmod's signals, with the pull-ups the selects have
  wire sck = uio_oe[3] & uio_out[3];
  wire mosi = uio_oe[1] ? uio_out[1] : 1'b1;
  wire csn_a = uio_oe[6] ? uio_out[6] : 1'b1;
  wire csn_b = uio_oe[7] ? uio_out[7] : 1'b1;
  wire dout_b, hdat_o, hdat_oe;

  assign pin_out = {2'b11, 1'b0, hdat_o, uio_out[3:0]};
  assign pin_oe = {2'b11, 1'b0, hdat_oe, uio_oe[3:0]};
  assign uio_in = {3'b111, dout_b, pin_in[3:0]};

  tt_um_pettit_microcomputer user_project (
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (1'b1),
      .clk    (clk),
      .rst_n  (rst_n)
  );

  pmod_io u_pmod (
      .clk(osc),
      .sck(sck), .mosi(mosi), .csn_a(csn_a), .csn_b(csn_b), .dout_b(dout_b),
      .kb_col_n(), .kb_row_n(4'hF),               // no matrix here: the host presses the keys
      .hclk(pin_in[5]), .hdat_i(pin_in[4]), .hdat_o(hdat_o), .hdat_oe(hdat_oe)
  );
endmodule
