/*
 * Copyright (c) 2026 Ken Pettit
 * SPDX-License-Identifier: Apache-2.0
 *
 * The MicroCPU core: the logic of tt_um_pettit_microcpu (the micro tile), a
 * bit-serial 4-bit accumulator CPU, see docs/info.md.  Four differences
 * from the micro tile, which has no room for them:
 *   - a clock enable, so that the computer around it can take as long as it
 *     needs to fetch a word.  It stops the core between words (ph = 0), when
 *     every register is back in place;
 *   - the reset clears every register, not only the PC;
 *   - the state is on ports instead of being multiplexed on eight pins;
 *   - the PC is 16 bits, not 12, and rotates four bits a clock, not three.
 *
 * An instruction takes four enabled clocks, the least significant bit first;
 * ui_in holds it for the four.  The word after a JMP (pend = 1) is a 16-bit
 * address, four bits a clock on ui_in[3:0], bits 3:0 first.
 */

`default_nettype none

module microcpu_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        ce,         // clock enable
    input  wire [7:0]  ui_in,      // the instruction, or the address bits
    output wire [1:0]  ph_o,       // the clock of the word, 0..3
    output wire        pend_o,     // the next word is a jump's address
    output wire [15:0] pc_o,       // these are in place when ph = 0
    output wire [3:0]  a_o,
    output wire [3:0]  r0_o,
    output wire [3:0]  r1_o,
    output wire [3:0]  r2_o,
    output wire [3:0]  r3_o,
    output wire        c_o,
    output wire        z_o
);

  wire [3:0] op = ui_in[7:4];
  wire [3:0] n  = ui_in[3:0];

  reg  [1:0]  ph;                  // which bit this clock works on
  reg  [15:0] pc;
  reg  [3:0]  a, r0, r1, r2, r3;
  reg         c, z;
  reg         k, kp;               // the carries of the ALU and of the PC increment, between clocks
  reg         pend, jt;            // this word is a JMP's address; and the jump is taken

  wire first = (ph == 2'd0);
  wire last  = (ph == 2'd3);
  wire run   = ~pend;

  wire       nb = n[ph];                                       // this clock's bit of the operand
  wire [1:0] rs = n[1:0];
  wire       rb = rs[1] ? (rs[0] ? r3[0] : r2[0]) : (rs[0] ? r1[0] : r0[0]);

  // The adder, a bit a clock: x + y + carry
  wire is_ldi  = (op == 4'h0) | (op == 4'hE);                  // LDI IN
  wire is_imm  = (op == 4'h1) | (op == 4'h5);                  // ADI CPI
  wire is_arr  = (op == 4'h6) | ((op == 4'h7) & (n[3:2] == 2'b11));   // ADD ADC SUB SBC CMP
  wire is_inc  = (op == 4'h8) & n[3];                          // INC DEC
  wire is_sh   = (op == 4'h9) & (n[3:2] == 2'b00);             // the shifts; 9 with n >= 4 is for the host
  wire is_shr  = is_sh & ~n[1];                                // SHR RRC
  wire sub_r   = (op == 4'h7) | n[3];                          // SUB SBC CMP among is_arr
  wire x   = is_inc ? rb : a[0];
  wire y   = is_imm ? (op[2] ? ~nb : nb) :
             is_arr ? (sub_r ? ~rb : rb) :
             is_inc ? n[2] :
                      a[0];                                    // SHL RLC: A + A
  wire ci0 = is_imm ? op[2] :
             is_arr ? ((op == 4'h7) ? 1'b1 : (n[2] ? c : n[3])) :
             is_inc ? ~n[2] :
                      (n[0] & c);
  wire ci  = first ? ci0 : k;
  wire s   = x ^ y ^ ci;
  wire co  = (x & y) | (ci & (x ^ y));

  // Logic: AND OR XOR with n or a register
  wire       m  = op[2] & op[1] ? rb : nb;
  wire [1:0] lf = (op == 4'h7) ? n[3:2] : (op[1:0] - 2'd2);    // 0 and, 1 or, 2 xor
  wire       lg = (lf == 2'd0) ? (a[0] & m) : (lf == 2'd1) ? (a[0] | m) : (a[0] ^ m);
  wire is_lg = (op == 4'h2) | (op == 4'h3) | (op == 4'h4) | ((op == 4'h7) & (n[3:2] != 2'b11));

  // Shift right: the result bit is the next bit up, and at the end C or 0
  wire sh = last ? (n[0] & c) : a[1];

  wire res = is_ldi ? nb :
             (op == 4'h8) & ~n[3] ? rb :
             is_lg  ? lg :
             is_shr ? sh :
                      s;

  wire is_cmp = (op == 4'h5) | ((op == 4'h7) & (n[3:2] == 2'b11));
  wire is_st  = (op == 4'h8) & (n[3:2] == 2'b01);
  wire is_alu = ~op[3] | (op == 4'h8) | is_sh | (op == 4'hE);
  wire wr_a   = run & is_alu & ~is_cmp & ~is_st & ~is_inc;
  wire wr_r   = run & (is_st | is_inc);
  wire wr_z   = run & is_alu & ~is_st;
  wire wr_c   = run & (is_imm | is_arr | is_sh);
  wire rin    = is_st ? a[0] : res;
  wire [3:0] a_next = {wr_a ? res : a[0], a[3:1]};
  wire z_next = wr_z ? ((first | z) & ~res) : z;               // zero so far
  wire c_next = (wr_c & last) ? (is_shr ? k : co) : c;

  // Branches and jumps
  wire is_br  = (op == 4'hA) | (op == 4'hB) | (op == 4'hC) | (op == 4'hD);
  wire is_jmp = (op == 4'hF);
  wire [2:0] sel  = is_jmp ? n[2:0] : {1'b0, ~op[1], op[0]};  // A B C D -> 0 1 2 3
  wire cond = (sel == 3'd0) | ((sel == 3'd1) & z) | ((sel == 3'd2) & ~z) | ((sel == 3'd3) & c) | ((sel == 3'd4) & ~c)
            | (sel[2] & (sel[1] | sel[0]));                    // 5, 6, 7: CALL RET JPX

  // The PC, 16 bits, four bits a clock: + 1, or the page branch, or the JMP address
  wire [4:0] inc    = {1'b0, pc[3:0]} + {4'b0, first | kp};
  wire [3:0] br_ins = first ? n : pc[3:0];
  wire [3:0] ins    = pend ? (jt ? ui_in[3:0] : inc[3:0]) :
                      (is_br & cond) ? br_ins : inc[3:0];

  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      ph <= 2'd0; pc <= 16'd0; pend <= 1'b0; jt <= 1'b0;
      a <= 4'd0; r0 <= 4'd0; r1 <= 4'd0; r2 <= 4'd0; r3 <= 4'd0;
      k <= 1'b0; kp <= 1'b0; z <= 1'b0; c <= 1'b0;
    end else if (ce) begin
      ph <= ph + 2'd1;
      pc <= {ins, pc[15:4]};
      if (last) pend <= run & is_jmp;
      a  <= a_next;
      r0 <= {wr_r & (rs == 2'd0) ? rin : r0[0], r0[3:1]};
      r1 <= {wr_r & (rs == 2'd1) ? rin : r1[0], r1[3:1]};
      r2 <= {wr_r & (rs == 2'd2) ? rin : r2[0], r2[3:1]};
      r3 <= {wr_r & (rs == 2'd3) ? rin : r3[0], r3[3:1]};
      k  <= is_shr ? (first ? a[0] : k) : co;
      kp <= inc[4];
      z  <= z_next;
      c  <= c_next;
      if (run) jt <= cond;
    end

  assign ph_o = ph;   assign pend_o = pend; assign pc_o = pc;
  assign a_o  = a;    assign r0_o = r0;     assign r1_o = r1;
  assign r2_o = r2;   assign r3_o = r3;     assign c_o  = c;   assign z_o = z;

endmodule
