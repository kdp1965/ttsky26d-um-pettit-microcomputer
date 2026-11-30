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

  // ---- the instruction ---------------------------------------------------------
  wire [3:0] op = ui_in[7:4];      // the opcode
  wire [3:0] n  = ui_in[3:0];      // the operand: a constant, or a function and a register

  // ---- the state ---------------------------------------------------------------
  reg  [1:0]  ph;                  // the phase: which of the word's four clocks this is, and so
                                   //   which bit this clock works on (0 = the least significant)
  reg  [15:0] pc;                  // the program counter.  It rotates right four bits a clock,
                                   //   so pc[3:0] is the nibble being worked on
  reg  [3:0]  a, r0, r1, r2, r3;   // the accumulator and the registers.  Each rotates right one
                                   //   bit a clock: bit 0 is the bit being worked on, and the
                                   //   new bit goes in at bit 3.  After four clocks it is back
  reg         c, z;                // the carry and zero flags
  reg         k, kp;               // carries kept from one clock to the next: k of the adder
                                   //   (or the bit a right shift drops), kp of the PC increment
  reg         pend, jt;            // pend: this word is a JMP's address, not an instruction
                                   // jt:   and that jump is taken (its condition was true)

  wire first = (ph == 2'd0);       // the first clock of the word: bit 0
  wire last  = (ph == 2'd3);       // the last: bit 3
  wire run   = ~pend;              // this word is an instruction, so registers and flags may change

  // ---- this clock's bits of the operands ------------------------------------------
  wire       nb = n[ph];           // of the constant n: n is not rotated, so it is picked by the phase
  wire [1:0] rs = n[1:0];          // the register number rr of the register instructions
  wire       rb = rs[1] ? (rs[0] ? r3[0] : r2[0]) : (rs[0] ? r1[0] : r0[0]);   // of that register: its bit 0

  // ---- what kind of instruction ------------------------------------------------------
  wire is_ldi  = (op == 4'h0) | (op == 4'hE);                  // LDI IN: the result is the operand itself
  wire is_imm  = (op == 4'h1) | (op == 4'h5);                  // ADI CPI: A with the constant, through the adder
  wire is_arr  = (op == 4'h6) | ((op == 4'h7) & (n[3:2] == 2'b11));   // ADD ADC SUB SBC CMP: A with a register
  wire is_inc  = (op == 4'h8) & n[3];                          // INC DEC: a register with + 1 or - 1
  wire is_sh   = (op == 4'h9) & (n[3:2] == 2'b00);             // the shifts; 9 with n >= 4 is for the host
  wire is_shr  = is_sh & ~n[1];                                // SHR RRC: to the right
  wire sub_r   = (op == 4'h7) | n[3];                          // SUB SBC CMP among is_arr: subtract

  // ---- the adder: one full adder, used once a clock -------------------------------------
  // Every arithmetic instruction is x + y + carry, a bit a clock from bit 0 up,
  // with the carry out of one clock (k) the carry in of the next.  A subtraction
  // adds the inverse of the operand with a carry in of 1 (two's complement).
  //
  //            x      y           first carry in (ci0)
  //   ADI      A      n           0
  //   CPI      A      ~n          1                      A - n
  //   ADD      A      r           0
  //   ADC      A      r           C
  //   SUB CMP  A      ~r          1                      A - r
  //   SBC      A      ~r          C                      A - r - (not C)
  //   INC      r      0           1                      r + 1
  //   DEC      r      1           0                      r + 1111 = r - 1
  //   SHL      A      A           0                      A + A
  //   RLC      A      A           C                      A + A + C

  // x: the first operand's bit.  The register for INC and DEC, otherwise A.
  wire x   = is_inc ? rb : a[0];

  // y: the second operand's bit.  op[2] tells CPI (5) from ADI (1), n[2] DEC
  // (10 11 rr) from INC (10 10 rr).
  wire y   = is_imm ? (op[2] ? ~nb : nb) :
             is_arr ? (sub_r ? ~rb : rb) :
             is_inc ? n[2] :
                      a[0];                                    // SHL RLC: A + A

  // ci0: the carry into bit 0.  For opcode 6, n[3:2] is 00 ADD, 01 ADC, 10 SUB,
  // 11 SBC: with n[2] set it is C, otherwise n[3] (0 to add, 1 to subtract).
  // For the shifts n[0] set means "through the carry" (RLC).
  wire ci0 = is_imm ? op[2] :
             is_arr ? ((op == 4'h7) ? 1'b1 : (n[2] ? c : n[3])) :
             is_inc ? ~n[2] :
                      (n[0] & c);

  // ci: this clock's carry in: ci0 at bit 0, after that the carry kept in k.
  wire ci  = first ? ci0 : k;

  // s: the sum bit.  co: the carry out, which becomes k, and after bit 3 the C flag.
  wire s   = x ^ y ^ ci;
  wire co  = (x & y) | (ci & (x ^ y));

  // ---- logic: AND, OR, XOR of A with the constant or a register ---------------------------
  // m:  the other operand's bit: the register for opcodes 6 and 7, the constant
  //     for ANI ORI XRI (2 3 4).
  wire       m  = op[2] & op[1] ? rb : nb;

  // lf: which function, 0 and, 1 or, 2 xor: n[3:2] for opcode 7 (AND OR XOR r);
  //     for ANI ORI XRI the opcode less 2.
  wire [1:0] lf = (op == 4'h7) ? n[3:2] : (op[1:0] - 2'd2);    // 0 and, 1 or, 2 xor

  // lg: its result bit.
  wire       lg = (lf == 2'd0) ? (a[0] & m) : (lf == 2'd1) ? (a[0] | m) : (a[0] ^ m);
  wire is_lg = (op == 4'h2) | (op == 4'h3) | (op == 4'h4) | ((op == 4'h7) & (n[3:2] != 2'b11));

  // ---- shift right ------------------------------------------------------------------------
  // sh: the result bit is the bit above the one being worked on (a[1]); on the
  // last clock there is none, and what comes in at the top is C for RRC (n[0])
  // or 0 for SHR.  The bit that drops out, the old bit 0, is kept in k from the
  // first clock and becomes C at the end.
  wire sh = last ? (n[0] & c) : a[1];

  // ---- the result bit of this clock ---------------------------------------------------------
  // res: LDI and IN: the operand.  LD r (8, 00 rr): the register.  The logic
  // instructions: lg.  The right shifts: sh.  Everything else: the adder's sum.
  wire res = is_ldi ? nb :
             (op == 4'h8) & ~n[3] ? rb :
             is_lg  ? lg :
             is_shr ? sh :
                      s;

  // ---- where it goes --------------------------------------------------------------------------
  wire is_cmp = (op == 4'h5) | ((op == 4'h7) & (n[3:2] == 2'b11));   // CPI CMP: only the flags
  wire is_st  = (op == 4'h8) & (n[3:2] == 2'b01);                    // ST r: A into a register
  wire is_alu = ~op[3] | (op == 4'h8) | is_sh | (op == 4'hE);        // 0..7, 8, the shifts, IN: not branches, jumps or the host's
  wire wr_a   = run & is_alu & ~is_cmp & ~is_st & ~is_inc;           // the result goes into A
  wire wr_r   = run & (is_st | is_inc);                              // ... or into register rs
  wire wr_z   = run & is_alu & ~is_st;                               // Z follows the result
  wire wr_c   = run & (is_imm | is_arr | is_sh);                     // C does too (not for logic, loads, INC, DEC)

  // rin: the bit that goes into the register: A's for ST, the result for INC and DEC.
  wire rin    = is_st ? a[0] : res;

  // a_next: A rotated one place, with the result bit instead of its own if it is written.
  wire [3:0] a_next = {wr_a ? res : a[0], a[3:1]};

  // z_next: "every result bit so far was 0": it starts again at the first clock.
  wire z_next = wr_z ? ((first | z) & ~res) : z;               // zero so far

  // c_next: changes only on the last clock: the carry out of bit 3, or for a
  // right shift the bit that dropped out (kept in k).
  wire c_next = (wr_c & last) ? (is_shr ? k : co) : c;

  // ---- branches and jumps ------------------------------------------------------------------------
  wire is_br  = (op == 4'hA) | (op == 4'hB) | (op == 4'hC) | (op == 4'hD);   // BR BZ BNZ BC
  wire is_jmp = (op == 4'hF);                                                // JMP and its relatives

  // sel: the condition: the operand of a jump, or for a branch its opcode
  // (A B C D) turned into the same numbers: 0 always, 1 Z, 2 not Z, 3 C.
  wire [2:0] sel  = is_jmp ? n[2:0] : {1'b0, ~op[1], op[0]};  // A B C D -> 0 1 2 3

  // cond: it is true.  4 is "not C"; 5, 6 and 7 (CALL RET JPX) are always taken.
  wire cond = (sel == 3'd0) | ((sel == 3'd1) & z) | ((sel == 3'd2) & ~z) | ((sel == 3'd3) & c) | ((sel == 3'd4) & ~c)
            | (sel[2] & (sel[1] | sel[0]));                    // 5, 6, 7: CALL RET JPX

  // ---- the program counter: 16 bits, four bits a clock ---------------------------------------------
  // The nibble at pc[3:0] is replaced by `ins` and goes in at the top, so that
  // after four clocks every nibble has been replaced and is back in place.
  // inc:    the nibble + 1 on the first clock and + the carry (kp) after it:
  //         the PC + 1, a nibble a clock.  inc[4] is the carry to the next.
  // br_ins: for a branch that is taken: the low nibble becomes n (the first
  //         clock) and the other three stay, so the target is in the same page.
  // ins:    what goes in.  In a jump's address word (pend): the address nibble
  //         on ui_in[3:0] if the jump is taken (jt), else the PC + 1, so the
  //         address word is stepped over.  In an instruction: the branch
  //         target, or the PC + 1.
  wire [4:0] inc    = {1'b0, pc[3:0]} + {4'b0, first | kp};
  wire [3:0] br_ins = first ? n : pc[3:0];
  wire [3:0] ins    = pend ? (jt ? ui_in[3:0] : inc[3:0]) :
                      (is_br & cond) ? br_ins : inc[3:0];

  // ---- the registers ---------------------------------------------------------------------------------
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      ph <= 2'd0; pc <= 16'd0; pend <= 1'b0; jt <= 1'b0;
      a <= 4'd0; r0 <= 4'd0; r1 <= 4'd0; r2 <= 4'd0; r3 <= 4'd0;
      k <= 1'b0; kp <= 1'b0; z <= 1'b0; c <= 1'b0;
    end else if (ce) begin
      ph <= ph + 2'd1;                           // the next bit
      pc <= {ins, pc[15:4]};                     // the PC, a nibble on

      // On the last clock of an instruction: the next word is an address if
      // this was a jump (never after an address word itself: run is 0 then).
      if (last)
        pend <= run & is_jmp;
      a  <= a_next;

      // The four registers: each rotates, and the one named by rs takes the
      // new bit (rin) when the instruction writes a register.
      r0 <= {wr_r & (rs == 2'd0) ? rin : r0[0], r0[3:1]};
      r1 <= {wr_r & (rs == 2'd1) ? rin : r1[0], r1[3:1]};
      r2 <= {wr_r & (rs == 2'd2) ? rin : r2[0], r2[3:1]};
      r3 <= {wr_r & (rs == 2'd3) ? rin : r3[0], r3[3:1]};

      // k: the adder's carry for the next clock.  For a right shift it holds
      // the bit that drops out (A's bit 0 on the first clock) until the end.
      k  <= is_shr ? (first ? a[0] : k) : co;
      kp <= inc[4];                              // the PC increment's carry
      z  <= z_next;
      c  <= c_next;

      // jt: whether the jump is taken, decided while its instruction word is
      // here and used during the address word that follows.
      if (run)
        jt <= cond;
    end

  assign ph_o = ph;   assign pend_o = pend; assign pc_o = pc;
  assign a_o  = a;    assign r0_o = r0;     assign r1_o = r1;
  assign r2_o = r2;   assign r3_o = r3;     assign c_o  = c;   assign z_o = z;

endmodule
