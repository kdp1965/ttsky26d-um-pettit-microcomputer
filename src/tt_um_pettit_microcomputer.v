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
 *   ports     IN 0 = ui_in[3:0], IN 1 = ui_in[7:4]; OUT 0 = uo_out[3:0],
 *             OUT 1 = uo_out[7:4].  OUT 2..8 and IN 2..8 are 28 outputs and
 *             28 inputs on two MAX7301 port expanders that share the flash's
 *             SCK and MOSI: one selected by uio[6], all outputs, and one by
 *             uio[7], all inputs with pull-ups, its DOUT on uio[4] (a MAX7301
 *             always drives DOUT, so it cannot share the flash's MISO).
 *             Port p is the expander's P(4p-4) to P(4p-1), bit 0 the lowest.
 *   timer     a 24-bit counter of the clock.  IN 9, IN 10 and IN 11 read its
 *             bits 15:12, 19:16 and 23:20 (at 10 MHz a count every 0.41 ms,
 *             6.6 ms and 105 ms), and OUT 9 clears it, whatever A is.
 *             IN 12..14 read 0.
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
 * An access to an expander is one 16-bit frame for OUT (the eight ports from
 * the nibble's first, with the next nibble as it was last written) and two
 * for IN (the read command, then a no-op while the data comes back).  The
 * flash is deselected for it, so the next word starts a new read.  After a
 * reset, when the memory is cleared, the chip sets the expanders up: port
 * directions, the outputs low, and out of shutdown.
 *
 * Debug mode: if ui_in is A8h when the memory has been cleared after a
 * reset (1024 clocks), ui_in and uo_out become a debug port until the next
 * reset.  ui_in[3] high halts the program between two words, and it starts
 * halted, before the first; a rising edge on ui_in[4] then runs one word.
 * ui_in[2:0] chooses what uo_out shows:
 *   0 {OUT 1, OUT 0}      4 {R1, R0}
 *   1 PC[7:0]             5 {R3, R2}
 *   2 PC[15:8]            6 the last instruction, as the core got it
 *   3 {A, Z, C, the next word is an address, halted}
 *   7 {memory[R1:R0], 0, the stack pointer}
 * IN 0 and IN 1 still read ui_in.
 *
 * While rst_n is low all the bidirectional pins are inputs, so that the
 * flash can be programmed from outside (the demo board's RP2350); the selects
 * need pull-ups.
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
             S_POST = 4'd8,     // OUT, STM and STN
             S_INIT = 4'd9,     // the next frame of the expanders' set-up
             S_IO0  = 4'd10,    // a frame to an expander: deselect the flash,
             S_IO1  = 4'd11,    //   select the expander,
             S_IOF  = 4'd12,    //   16 bits,
             S_IO2  = 4'd13,    //   deselect it: that is when it acts
             S_DEC2 = 4'd14;    // IN from an expander: the nibble it sent

  // ---- the core -----------------------------------------------------------
  reg  [3:0]  state;
  reg  [7:0]  uiw;              // the instruction as the core gets it
  reg  [15:0] jaddr;            // the address, for the word after a jump
  wire [1:0]  ph;
  wire        pend;
  wire [15:0] pc;
  wire [3:0]  a, r0, r1, r2, r3;
  wire        cf, zf;
  wire        ce = (state == S_EX);
  wire [3:0]  jbits = (ph == 2'd0) ? jaddr[3:0] : (ph == 2'd1) ? jaddr[7:4] :
                      (ph == 2'd2) ? jaddr[11:8] : jaddr[15:12];

  microcpu_core u_core (
      .clk(clk), .rst_n(rst_n), .ce(ce),
      .ui_in(pend ? {4'b0, jbits} : uiw),
      .ph_o(ph), .pend_o(pend), .pc_o(pc), .a_o(a),
      .r0_o(r0), .r1_o(r1), .r2_o(r2), .r3_o(r3), .c_o(cf), .z_o(zf)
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

  // ---- the expanders --------------------------------------------------------
  reg         ioa_n, iob_n;     // their selects
  reg         io_b, io_rd;      // this frame: to the input expander; a read
  reg         io_second;        // the second frame of a read
  reg  [1:0]  io_ret;           // where to go after it: 0 set-up, 1 IN, 2 OUT
  reg  [4:0]  idx;              // the frame of the set-up
  reg  [27:0] osh;              // the outputs as last written
  // set-up: 0..6 the output expander's ports as outputs, 7..10 low, 11 run;
  // 12..18 the input expander's ports as inputs with pull-ups, 19 run
  wire [4:0]  idb = idx - 5'd12;
  wire [4:0]  idc = idx - 5'd7;
  wire [15:0] init_frame = (idx <  5'd7)  ? {5'b00001, idx[2:0] + 3'd1, 8'h55} :
                           (idx <  5'd11) ? {3'b010, idc[1:0], 3'b100, 8'h00} :
                           (idx == 5'd11) ? 16'h0401 :
                           (idx <  5'd19) ? {5'b00001, idb[2:0] + 3'd1, 8'hFF} : 16'h0401;
  wire [15:0] w = sh;           // the word, in S_DEC

  // ---- the ports ------------------------------------------------------------
  reg  [7:0] in_m, in_s;        // ui_in through two flops
  reg  [3:0] out0, out1;
  wire [3:0] n = w[3:0];
  reg  [23:0] timer;
  wire [3:0] inport = (n == 4'd0) ? in_s[3:0] : (n == 4'd1) ? in_s[7:4] :
                      (n == 4'd9) ? timer[15:12] : (n == 4'd10) ? timer[19:16] :
                      (n == 4'd11) ? timer[23:20] : 4'd0;
  wire       in_x  = (w[7:4] == 4'hE) & (n >= 4'd2) & (n <= 4'd8);               // IN 2..8
  wire [2:0] ki    = n[2:0] - 3'd2;                                              // its nibble

  // ---- the stack ------------------------------------------------------------
  reg  [15:0] stk [0:7];
  reg  [2:0]  sp;               // the next free entry
  wire [2:0]  sp_m1 = sp - 3'd1;

  // ---- debug ----------------------------------------------------------------
  reg        dbg;               // debug mode
  reg        step_d, step_req;  // ui_in[4] a clock ago; a word to run while halted
  wire       hold   = dbg & in_s[3] & ~step_req;       // wait before the next word
  wire       halted = hold & (state == S_SPI0);
  reg  [7:0] view;
  always @* case (in_s[2:0])
    3'd0: view = {out1, out0};
    3'd1: view = pc[7:0];
    3'd2: view = pc[15:8];
    3'd3: view = {a, zf, cf, pend, halted};
    3'd4: view = {r1, r0};
    3'd5: view = {r3, r2};
    3'd6: view = uiw;
    default: view = {rdata, 1'b0, sp};
  endcase
  assign uo_out = dbg ? view : {out1, out0};

  reg        clr;               // clearing the memory after a reset
  reg  [7:0] cnt;
  reg        was_pend;          // the word just done was an address
  reg        last_ret, last_jpx;   // the instruction before this address word
  wire       is_store = ~was_pend & (uiw[7:4] == 4'h9) & (uiw[3:1] == 3'b111);     // STN, STM
  wire       is_out   = ~was_pend & (uiw[7:4] == 4'h9) & (uiw[3:0] >= 4'd4) & ~is_store;
  wire       out_x    = is_out & (uiw[3:0] >= 4'd6) & (uiw[3:0] <= 4'd12);       // OUT 2..8
  wire [3:0] ko4      = uiw[3:0] - 4'd6;
  wire [2:0] ko       = ko4[2:0];                                                // its nibble
  wire [31:0] osh_up  = {4'd0, osh} >> {ko, 2'b00};
  wire [3:0] osh_next = osh_up[7:4];                                             // the nibble above it

  integer i, j;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      state <= S_W0; clr <= 1'b1; cnt <= 8'd0; we <= 1'b0; waddr <= 8'd0; wdata <= 4'd0;
      cs_n <= 1'b1; sck <= 1'b0; so <= 32'd0; sh <= 16'd0; bcnt <= 6'd0; npc <= 16'd0;
      uiw <= 8'd0; jaddr <= 16'd0; was_pend <= 1'b0; last_ret <= 1'b0; last_jpx <= 1'b0;
      out0 <= 4'd0; out1 <= 4'd0; sp <= 3'd0; in_m <= 8'd0; in_s <= 8'd0;
      for (i = 0; i < 8; i = i + 1) stk[i] <= 16'd0;
      ioa_n <= 1'b1; iob_n <= 1'b1; io_b <= 1'b0; io_rd <= 1'b0; io_second <= 1'b0; io_ret <= 2'd0;
      idx <= 5'd0; osh <= 28'd0; timer <= 24'd0; dbg <= 1'b0; step_d <= 1'b0; step_req <= 1'b0;
    end else begin
      in_m <= ui_in; in_s <= in_m;
      timer <= ((state == S_POST) & is_out & (uiw[3:0] == 4'd13)) ? 24'd0 : timer + 24'd1;   // OUT 9
      step_d <= in_s[4];
      if (dbg & in_s[4] & ~step_d) step_req <= 1'b1;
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
          else begin
            clr <= 1'b0; state <= clr ? S_INIT : S_SPI0;
            if (clr) dbg <= (in_s == 8'hA8);
          end
        end
        S_SPI0:
          if (hold) ;                           // halted by the debug port
          else if (!cs_n & (pc == npc)) begin   // the flash is about to send this word
            bcnt <= 6'd32; state <= S_SPI; step_req <= 1'b0;
          end else if (!cs_n) cs_n <= 1'b1;     // somewhere else: deselect for a clock, then
          else begin                            // a new read
            cs_n <= 1'b0; bcnt <= 6'd0;
            so <= {8'h03, 7'd0, pc, 1'b0};
            state <= S_SPI; step_req <= 1'b0;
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
            if (in_x) begin
              so[31:16] <= {1'b1, 7'h44 + {2'b00, ki, 2'b00}, 8'h00};
              io_b <= 1'b1; io_rd <= 1'b1; io_ret <= 2'd1;
            end
            if (w[7:0] == 8'hF5) begin stk[sp] <= pc + 16'd2; sp <= sp + 3'd1; end
            last_ret <= (w[7:0] == 8'hF6);
            last_jpx <= (w[7:0] == 8'hF7);
          end
          state <= (~pend & in_x) ? S_IO0 : S_EX;
        end
        S_DEC2: begin uiw[3:0] <= sh[3:0]; state <= S_EX; end
        S_EX: if (ph == 2'd3) state <= S_POST;
        S_POST: begin
          if (is_out & (uiw[3:0] == 4'd4)) out0 <= a;
          if (is_out & (uiw[3:0] == 4'd5)) out1 <= a;
          if (out_x) begin
            for (j = 0; j < 7; j = j + 1) if (ko == j) osh[4*j +: 4] <= a;
            so[31:16] <= {1'b0, 7'h44 + {2'b00, ko, 2'b00}, osh_next, a};
            io_b <= 1'b0; io_rd <= 1'b0; io_ret <= 2'd2;
          end
          state <= is_store ? S_W0 : out_x ? S_IO0 : S_SPI0;
        end
        S_INIT: begin
          so[31:16] <= init_frame;
          io_b <= (idx >= 5'd12); io_rd <= 1'b0; io_ret <= 2'd0;
          state <= S_IO0;
        end
        S_IO0: begin cs_n <= 1'b1; io_second <= 1'b0; state <= S_IO1; end
        S_IO1: begin
          if (io_b) iob_n <= 1'b0; else ioa_n <= 1'b0;
          bcnt <= 6'd0; state <= S_IOF;
        end
        S_IOF:
          if (!sck) begin
            sck <= 1'b1; sh <= {sh[14:0], uio_in[4]};
          end else begin
            sck <= 1'b0; so <= {so[30:0], 1'b0}; bcnt <= bcnt + 6'd1;
            if (bcnt == 6'd15) state <= S_IO2;
          end
        S_IO2: begin
          ioa_n <= 1'b1; iob_n <= 1'b1;
          if (io_rd & ~io_second) begin         // a no-op, and the data comes back
            io_second <= 1'b1; so[31:16] <= 16'd0; state <= S_IO1;
          end else if (io_ret == 2'd0) begin
            idx <= idx + 5'd1;
            state <= (idx == 5'd19) ? S_SPI0 : S_INIT;
          end else state <= (io_ret == 2'd1) ? S_DEC2 : S_SPI0;
        end
        default: state <= S_SPI0;
      endcase
    end

  // The QSPI Pmod's pins: 0 CS (flash), 1 MOSI, 2 MISO, 3 SCK, 5 the flash's
  // HOLD (high).  4, the flash's WP there, is the input expander's DOUT; 6 and
  // 7, the selects of the Pmod's two RAMs, are the selects of the expanders.
  assign uio_out = {iob_n, ioa_n, 1'b1, 1'b0, sck, 1'b0, so[31], cs_n};
  assign uio_oe  = rst_n ? 8'b11101011 : 8'b00000000;

  wire _unused = &{ena, uio_in[7:5], uio_in[3], uio_in[1:0], ko4[3], osh_up[31:8], osh_up[3:0], idb[4:3], idc[4:2], 1'b0};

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
