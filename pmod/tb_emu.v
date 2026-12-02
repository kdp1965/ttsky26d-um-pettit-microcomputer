// SPDX-License-Identifier: Apache-2.0
// max7301_emu on its own: the registers the MicroComputer does not use (the
// single ports, reads at the top of the range, the configuration read back).
//   iverilog -o tb_emu tb_emu.v max7301_emu.v && vvp tb_emu
`default_nettype none
`timescale 1ns / 1ps
module tb_emu;
  reg csn, sck = 0, din = 0;
  reg [31:4] pins = 0;
  wire dout;
  wire [31:4] out, oe, pu;
  max7301_emu dut (.csn(csn), .sck(sck), .din(din), .dout(dout), .pin_in(pins), .pin_out(out), .pin_oe(oe), .pin_pu(pu), .f_read(), .f_addr());

  integer checks = 0, fails = 0, i;
  reg [15:0] got;

  task frame(input [15:0] f);             // 16 bits; got = what came back
    begin
      #20 csn = 0;
      for (i = 15; i >= 0; i = i - 1) begin
        din = f[i]; #20 got = {got[14:0], dout}; sck = 1; #20 sck = 0;
      end
      #20 csn = 1; #20;
    end
  endtask
  task wr(input [6:0] a, input [7:0] d); frame({1'b0, a, d}); endtask
  task rd(input [6:0] a); begin frame({1'b1, a, 8'h00}); frame(16'h0000); end endtask
  task expect8(input [7:0] want, input [255:0] what);
    begin
      checks = checks + 1;
      if (got[7:0] !== want) begin fails = fails + 1; $display("FAIL %0s: %02x, expected %02x", what, got[7:0], want); end
    end
  endtask
  task expect28(input [27:0] v, input [27:0] want, input [255:0] what);
    begin
      checks = checks + 1;
      if (v !== want) begin fails = fails + 1; $display("FAIL %0s: %07x, expected %07x", what, v, want); end
    end
  endtask

  initial begin
    #1 csn = 1; #1;
    // power-up: shutdown, every port an input without pull-up
    expect28(oe, 0, "oe at power-up"); expect28(pu, 0, "pu at power-up");
    rd(7'h04); expect8(8'h00, "configuration at power-up");
    rd(7'h09); expect8(8'hAA, "port configuration at power-up");
    rd(7'h0F); expect8(8'hAA, "port configuration at power-up");
    // inputs read the pins, also in shutdown
    pins = 28'hC3A5F01;
    rd(7'h44); expect8(8'h01, "P4..P11");
    rd(7'h4C); expect8(8'h5F, "P12..P19");
    rd(7'h5C); expect8(8'h0C, "P28..P31 and nothing above");
    rd(7'h40); expect8(8'h10, "P0..P7: P0..P3 are not there");
    rd(7'h24); expect8(8'h01, "P4 alone");
    rd(7'h25); expect8(8'h00, "P5 alone");
    rd(7'h3F); expect8(8'h01, "P31 alone");
    rd(7'h23); expect8(8'h00, "P3 alone");
    // the echo: a frame comes back 16 clocks later
    frame(16'h0000); frame(16'h1234 & 16'h7FFF & 16'h00FF); frame(16'h0000);
    checks = checks + 1; if (got !== 16'h0034) begin fails = fails + 1; $display("FAIL echo %04x", got); end
    // P4..P11 outputs, P12..P15 inputs with pull-up, the rest as they were; still in shutdown
    wr(7'h09, 8'h55); wr(7'h0A, 8'h55); wr(7'h0B, 8'hFF);
    expect28(oe, 0, "oe in shutdown"); expect28(pu, 0, "pu in shutdown");
    wr(7'h04, 8'h81);
    rd(7'h04); expect8(8'h81, "configuration");
    rd(7'h0B); expect8(8'hFF, "port configuration");
    expect28(oe, 28'h00000FF, "oe"); expect28(pu, 28'h0000F00, "pu");
    // writes: 8 ports, one port, across the top
    wr(7'h44, 8'hA6); expect28(out, 28'h00000A6, "latches after 0x44");
    wr(7'h25, 8'h00); wr(7'h24, 8'h01); expect28(out, 28'h00000A5, "latches after P5 = 0, P4 = 1");
    wr(7'h5E, 8'hFF); expect28(out, 28'hC0000A5, "latches after 0x5E");
    wr(7'h42, 8'h00); expect28(out, 28'hC000080, "latches after 0x42 (P2..P9)");
    wr(7'h3F, 8'h00); expect28(out, 28'h4000080, "latches after P31 = 0");
    // an output reads its latch, an input its pin
    pins = 28'h0000F0F;
    rd(7'h44); expect8(8'h80, "outputs read their latches");
    rd(7'h4C); expect8(8'h0F, "inputs read their pins");
    // back to shutdown: the configuration stays, the ports let go
    wr(7'h04, 8'h00);
    expect28(oe, 0, "oe back in shutdown");
    rd(7'h09); expect8(8'h55, "port configuration kept");
    $display("%0d checks, %0d failures", checks, fails);
    $finish;
  end
endmodule
