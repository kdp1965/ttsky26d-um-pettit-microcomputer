/*
 * Copyright (c) 2026 Ken Pettit
 * SPDX-License-Identifier: Apache-2.0
 *
 * MicroComputer: the MicroCPU core (microcpu_core.v, the CPU of the micro
 * tile tt_um_pettit_microcpu) with everything its host did for it, on the
 * chip:
 *
 *   program   65536 words in an SPI flash on the bidirectional pins (the
 *             pinout of the Tiny Tapeout QSPI Pmod).  The word at address PC
 *             is the two bytes at flash address 2 * PC, the high byte first:
 *             an instruction is the low 8 bits, the word after a jump is a
 *             16-bit address.
 *   memory    256 nibbles (latches), at {R1, R0} for LDM and STM and at
 *             {R3, R2} for STN.  A reset clears it.
 *   stack     8 return addresses for CALL and RET.  It wraps.
 *   ports     IN 0 = ui_in[3:0], IN 1 = ui_in[7:4], the other inputs read 0;
 *             OUT 0 = uo_out[3:0], OUT 1 = uo_out[7:4].
 *
 * The flash is read with command 03h and SCK = clk / 2, and stays selected
 * after a word: while the program runs straight on, the next word is only
 * its 16 bits, and a word takes 39 clocks (32 for the flash, the core's
 * four, three around them).  After a branch or jump that is taken the read
 * starts again with the command and a 24-bit address: 105 clocks.  A store
 * to memory adds four.  The core is stopped by its clock enable while the
 * word is fetched; between words its registers are in place, so the host
 * logic here reads PC, A and R0..R3 directly.
 *
 * While rst_n is low all the bidirectional pins are inputs, so that the
 * flash can be programmed from outside (the demo board's RP2350).
 */

`default_nettype none

module tt_um_pettit_microcomputer (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  localparam S_W0   = 4'd0,     // a memory write: address and data to their registers,
             S_W1   = 4'd1,     //   a clock for them to settle,
             S_W2   = 4'd2,     //   the row's latches open,
             S_W3   = 4'd3,     //   and closed again before anything changes
             S_SPI0 = 4'd4,     // select the flash
             S_SPI  = 4'd5,     // 48 bits
             S_DEC  = 4'd6,     // what the core gets for this word
             S_EX   = 4'd7,     // the core's four clocks
             S_POST = 4'd8;     // OUT, STM and STN

  // ---- the core -----------------------------------------------------------
  reg  [3:0]  state;
  reg  [7:0]  uiw;              // the instruction as the core gets it
  reg  [15:0] jaddr;            // the address, for the word after a jump
  wire [1:0]  ph;
  wire        pend;
  wire [15:0] pc;
  wire [3:0]  a, r0, r1, r2, r3;
  wire        c_unused, z_unused;
  wire        ce = (state == S_EX);
  wire [3:0]  jbits = (ph == 2'd0) ? jaddr[3:0] : (ph == 2'd1) ? jaddr[7:4] :
                      (ph == 2'd2) ? jaddr[11:8] : jaddr[15:12];

  microcpu_core u_core (
      .clk(clk), .rst_n(rst_n), .ce(ce),
      .ui_in(pend ? {4'b0, jbits} : uiw),
      .ph_o(ph), .pend_o(pend), .pc_o(pc), .a_o(a),
      .r0_o(r0), .r1_o(r1), .r2_o(r2), .r3_o(r3), .c_o(c_unused), .z_o(z_unused)
  );

  // ---- the data memory ------------------------------------------------------
  reg        we;                // one clock, with waddr and wdata still for a clock on each side
  reg  [7:0] waddr;
  reg  [3:0] wdata;
  wire [3:0] rdata;
  microcomputer_ram u_ram (.we(we), .waddr(waddr), .wdata(wdata), .raddr({r1, r0}), .rdata(rdata));

  // ---- the flash ------------------------------------------------------------
  reg         cs_n, sck;
  reg  [31:0] so;               // the command and the address, most significant bit first
  reg  [15:0] sh;               // the data
  reg  [5:0]  bcnt;
  reg  [15:0] npc;              // the word the flash sends next, while it stays selected
  wire        miso = uio_in[2];
  wire [15:0] w = sh;           // the word, in S_DEC

  // ---- the ports ------------------------------------------------------------
  reg  [7:0] in_m, in_s;        // ui_in through two flops
  reg  [3:0] out0, out1;
  wire [3:0] n = w[3:0];
  wire [3:0] inport = (n == 4'd0) ? in_s[3:0] : (n == 4'd1) ? in_s[7:4] : 4'd0;
  assign uo_out = {out1, out0};

  // ---- the stack ------------------------------------------------------------
  reg  [15:0] stk [0:7];
  reg  [2:0]  sp;               // the next free entry
  wire [2:0]  sp_m1 = sp - 3'd1;

  reg        clr;               // clearing the memory after a reset
  reg  [7:0] cnt;
  reg        was_pend;          // the word just done was an address
  reg        last_ret, last_jpx;   // the instruction before this address word
  wire       is_store = ~was_pend & (uiw[7:4] == 4'h9) & (uiw[3:1] == 3'b111);     // STN, STM
  wire       is_out   = ~was_pend & (uiw[7:4] == 4'h9) & (uiw[3:0] >= 4'd4) & ~is_store;

  integer i;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      state <= S_W0; clr <= 1'b1; cnt <= 8'd0; we <= 1'b0; waddr <= 8'd0; wdata <= 4'd0;
      cs_n <= 1'b1; sck <= 1'b0; so <= 32'd0; sh <= 16'd0; bcnt <= 6'd0; npc <= 16'd0;
      uiw <= 8'd0; jaddr <= 16'd0; was_pend <= 1'b0; last_ret <= 1'b0; last_jpx <= 1'b0;
      out0 <= 4'd0; out1 <= 4'd0; sp <= 3'd0; in_m <= 8'd0; in_s <= 8'd0;
      for (i = 0; i < 8; i = i + 1) stk[i] <= 16'd0;
    end else begin
      in_m <= ui_in; in_s <= in_m;
      we <= (state == S_W1);
      case (state)
        S_W0: begin
          waddr <= clr ? cnt : (uiw[0] ? {r1, r0} : {r3, r2});
          wdata <= clr ? 4'd0 : a;
          state <= S_W1;
        end
        S_W1: state <= S_W2;
        S_W2: state <= S_W3;
        S_W3: begin
          cnt <= cnt + 8'd1;
          if (clr & (cnt != 8'd255)) state <= S_W0;
          else begin clr <= 1'b0; state <= S_SPI0; end
        end
        S_SPI0:
          if (!cs_n & (pc == npc)) begin        // the flash is about to send this word
            bcnt <= 6'd32; state <= S_SPI;
          end else if (!cs_n) cs_n <= 1'b1;     // somewhere else: deselect for a clock, then
          else begin                            // a new read
            cs_n <= 1'b0; bcnt <= 6'd0;
            so <= {8'h03, 7'd0, pc, 1'b0};
            state <= S_SPI;
          end
        S_SPI:
          if (!sck) begin
            sck <= 1'b1; sh <= {sh[14:0], miso};
          end else begin
            sck <= 1'b0; so <= {so[30:0], 1'b0}; bcnt <= bcnt + 6'd1;
            if (bcnt == 6'd47) begin npc <= pc + 16'd1; state <= S_DEC; end
          end
        S_DEC: begin
          was_pend <= pend;
          if (pend) begin
            jaddr <= last_ret ? stk[sp_m1] : last_jpx ? {pc[15:12], a, r1, r0} : w;
            if (last_ret) sp <= sp_m1;
          end else begin
            uiw <= (w[7:4] == 4'hE) ? {4'hE, (n == 4'd15) ? rdata : inport} : w[7:0];
            if (w[7:0] == 8'hF5) begin stk[sp] <= pc + 16'd2; sp <= sp + 3'd1; end
            last_ret <= (w[7:0] == 8'hF6);
            last_jpx <= (w[7:0] == 8'hF7);
          end
          state <= S_EX;
        end
        S_EX: if (ph == 2'd3) state <= S_POST;
        S_POST: begin
          if (is_out & (uiw[3:0] == 4'd4)) out0 <= a;
          if (is_out & (uiw[3:0] == 4'd5)) out1 <= a;
          state <= is_store ? S_W0 : S_SPI0;
        end
        default: state <= S_SPI0;
      endcase
    end

  // The QSPI Pmod: 0 CS (flash), 1 MOSI, 2 MISO, 3 SCK, 4 and 5 the flash's
  // WP and HOLD (high), 6 and 7 the selects of its two RAMs (high: not used)
  assign uio_out = {2'b11, 2'b11, sck, 1'b0, so[31], cs_n};
  assign uio_oe  = rst_n ? 8'b11111011 : 8'b00000000;

  wire _unused = &{ena, uio_in[7:3], uio_in[1:0], c_unused, z_unused, 1'b0};

endmodule

// 256 nibbles of latches.  A row's enable is the write pulse, which comes from
// a flop, gated by the decode of an address that is not changing.
module microcomputer_ram (
    input  wire       we,
    input  wire [7:0] waddr,
    input  wire [3:0] wdata,
    input  wire [7:0] raddr,
    output wire [3:0] rdata
);
  wire [1023:0] q;
  genvar g;
  generate
    for (g = 0; g < 256; g = g + 1) begin : g_row
      microcomputer_row u_row (.le(we & (waddr == g)), .d(wdata), .q(q[4*g +: 4]));
    end
  endgenerate
  assign rdata = q[{raddr, 2'b00} +: 4];
endmodule

module microcomputer_row (
    input  wire       le,
    input  wire [3:0] d,
    output reg  [3:0] q
);
  /* verilator lint_off LATCH */
  always @* if (le) q = d;
  /* verilator lint_on LATCH */
endmodule
