// SPDX-FileCopyrightText: © 2026 Ken Pettit
// SPDX-License-Identifier: Apache-2.0
//
// Two wires from a host (the demo board's RP2350) to sixteen 32-bit
// registers: HCLK, driven by the host, and HDAT, driven by the host except
// while a read's data comes back.  Both idle high.  The host's edges may be
// as slow as it likes; they are sampled with clk (a few clocks per level).
//
//   start    HDAT falls while HCLK is high (then HCLK falls)
//   command  8 bits, first bit first: 1 = read, three zeros, the register
//   write    32 bits of data, bit 31 first; the register is written with the 32nd
//   read     the host lets go of HDAT and gives one clock; from that clock's
//            falling edge the link drives bit 31, and the next bit after each
//            of the next 32 falling edges; it lets go after the 32nd
//   stop     HDAT rises while HCLK is high
//
// The host changes HDAT while HCLK is low and the link samples it when HCLK
// rises; the host samples a read's bits while HCLK is high.  A start or a
// stop at any moment makes the link let go of HDAT.

`default_nettype none

module pmod_host_link (
    input  wire        clk,
    input  wire        hclk,
    input  wire        hdat_i,
    output reg         hdat_o,
    output reg         hdat_oe,
    output reg  [ 3:0] addr,      // the register of the command
    output reg         wr,        // one clk: write wdata to register addr
    output reg  [31:0] wdata,
    input  wire [31:0] rdata      // register addr
);
  reg [2:0] cs, ds;               // synchronizers: [1] now, [2] one clock ago
  reg       active;
  reg       rw;
  reg [5:0] n;                    // rising edges of HCLK since the start
  reg [31:0] sh;

  initial begin
    cs = 3'd0; ds = 3'd0; active = 1'b0; rw = 1'b0; n = 6'd0; sh = 32'd0;
    hdat_o = 1'b0; hdat_oe = 1'b0; addr = 4'd0; wr = 1'b0; wdata = 32'd0;
  end

  wire c = cs[1], c_old = cs[2];
  wire d = ds[1], d_old = ds[2];
  wire start = c & c_old & d_old & ~d;
  wire stop = c & c_old & ~d_old & d;
  wire rise = c & ~c_old;
  wire fall = ~c & c_old;

  always @(posedge clk) begin
    cs <= {cs[1:0], hclk};
    ds <= {ds[1:0], hdat_i};
    wr <= 1'b0;

    if (start) begin
      active  <= 1'b1;
      n       <= 6'd0;
      hdat_oe <= 1'b0;
    end else if (stop) begin
      active  <= 1'b0;
      hdat_oe <= 1'b0;
    end else if (active) begin
      if (rise) begin
        // the command, then a write's data
        if (n < 6'd8 || (!rw && n < 6'd40))
          sh <= {sh[30:0], d};
        if (!rw && n == 6'd39) begin
          wdata <= {sh[30:0], d};
          wr    <= 1'b1;
        end
        if (n != 6'd63)
          n <= n + 6'd1;
      end
      if (fall) begin
        if (n == 6'd8) begin                  // the command is in
          rw   <= sh[7];
          addr <= sh[3:0];
        end
        if (rw && n == 6'd9) begin            // after the turn-round clock
          sh      <= rdata;
          hdat_o  <= rdata[31];
          hdat_oe <= 1'b1;
        end
        if (rw && n >= 6'd10 && n <= 6'd40) begin
          sh     <= {sh[30:0], 1'b0};
          hdat_o <= sh[30];
        end
        if (rw && n == 6'd41)
          hdat_oe <= 1'b0;
      end
    end
  end
endmodule
