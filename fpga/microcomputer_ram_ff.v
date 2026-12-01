// SPDX-License-Identifier: Apache-2.0
// The MicroComputer's memory for the FPGA build: the chip's 256 nibbles are
// latches (microcomputer_ram in src/), which an iCE40 does not have, so here
// they are flip-flops.  The write pulse `we` is high for one clock with the
// address and data still around it, so one clock edge inside it does the same.
`default_nettype none

module microcomputer_ram_ff (
    input  wire       clk,
    input  wire       we,
    input  wire [7:0] waddr,
    input  wire [3:0] wdata,
    input  wire [7:0] raddr,
    output wire [3:0] rdata
);
  reg [3:0] mem [0:255];
  always @(posedge clk) if (we) mem[waddr] <= wdata;
  assign rdata = mem[raddr];
endmodule
