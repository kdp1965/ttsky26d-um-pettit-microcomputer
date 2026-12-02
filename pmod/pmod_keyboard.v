// SPDX-FileCopyrightText: © 2026 Ken Pettit
// SPDX-License-Identifier: Apache-2.0
//
// A keyboard for the MicroComputer: a matrix of 8 columns by 4 rows scanned
// and debounced, the keys that go down queued (8 of them), and the key at the
// head of the queue shown as two nibbles, the way the MicroCPU's calculator
// reads its keypad:
//
//   kind   0 no key, 1 a digit, 2 an operator, 3 a command, 4 a hexadecimal
//          digit A..F, 5 a function key
//   value  the digit 0..9; + - x / = 1..4; = C . +/- root % = 1..6;
//          A..F = 10..15; F1..F6 = 1..6
//
// The matrix (key number = 4 x column + row):
//
//            col 0   1   2   3   4    5    6   7
//   row 0        7   8   9   /   C    A    B   C
//   row 1        4   5   6   x  +/-   D    E   F
//   row 2        1   2   3   -  root  F1   F2  F3
//   row 3        0   .   =   +   %    F4   F5  F6
//
// One column at a time is driven low (col_n; the others are high, or let go
// if the pins are made open-drain with col_n as the enable), and a key that
// is down pulls its row low (row_n, with pull-ups).  A column is driven for
// SCAN_DIV clocks and sampled at the end, so the whole matrix every
// 8 x SCAN_DIV clocks (8 ms at 12 MHz).  A key has changed when two samples
// in a row say so.  Every key is followed on its own; without a diode per
// key, three keys down at the corners of a rectangle show a fourth.
//
// take: one clock, the head of the queue has been read.  key_valid falls
// with it and rises again, when there is another key, a clock after key_kind
// and key_value have changed: whoever samples the three from another clock
// domain must take the nibbles only if it saw key_valid high.
// A key that goes down while the queue is full is lost (overflow stays high
// until clear).

`default_nettype none

module pmod_keyboard #(
    parameter SCAN_DIV = 12000    // clocks a column
) (
    input  wire        clk,
    output wire [ 7:0] col_n,
    input  wire [ 3:0] row_n,
    input  wire        take,
    output reg         key_valid,
    output wire [ 3:0] key_kind,
    output wire [ 3:0] key_value,
    output reg  [ 3:0] count,     // keys in the queue (with the head)
    output reg         overflow,
    input  wire        clear,     // one clock: empty the queue
    output reg  [31:0] down       // the debounced keys
);
  // ---- the scan ------------------------------------------------------------
  reg [15:0] div;
  reg [ 2:0] col;
  reg [ 3:0] rows;                // the column's rows, sampled (1 = down)
  reg [ 1:0] r;                   // the row being looked at
  reg        busy;
  reg [31:0] last;                // the sample before

  initial begin
    div = 16'd0; col = 3'd0; rows = 4'd0; r = 2'd0; busy = 1'b0; last = 32'd0; down = 32'd0;
    key_valid = 1'b0; count = 4'd0; overflow = 1'b0;
  end

  assign col_n = ~(8'd1 << col);

  wire       tick = (div == SCAN_DIV - 1);
  wire [4:0] k = {col, r};        // the key being looked at
  wire       raw = rows[r];
  wire       changed = busy && (raw == last[k]) && (raw != down[k]);
  wire       press = changed && raw;

  always @(posedge clk) begin
    div <= tick ? 16'd0 : div + 16'd1;
    if (tick) begin               // the column has been driven long enough
      rows <= ~row_n;
      busy <= 1'b1;
      r    <= 2'd0;
    end else if (busy) begin      // its four keys, one a clock
      last[k] <= raw;
      if (changed)
        down[k] <= raw;
      r <= r + 2'd1;
      if (r == 2'd3) begin
        busy <= 1'b0;
        col  <= col + 3'd1;       // the next column, for the rest of the period
      end
    end
  end

  // ---- the queue -------------------------------------------------------------
  reg [4:0] mem  [0:7];
  reg [2:0] wp, rp;
  reg [4:0] head;                 // the key shown
  reg       head_ok;              // head is the key at rp
  integer   i;

  initial begin
    wp = 3'd0; rp = 3'd0; head = 5'd0; head_ok = 1'b0;
    for (i = 0; i < 8; i = i + 1) mem[i] = 5'd0;
  end

  wire full = count[3];
  wire push = press && !full;
  wire pop = take && key_valid;

  always @(posedge clk) begin
    if (clear) begin
      wp <= 3'd0; rp <= 3'd0; count <= 4'd0; overflow <= 1'b0; key_valid <= 1'b0; head_ok <= 1'b0;
    end else begin
      if (push) begin
        mem[wp] <= k;
        wp      <= wp + 3'd1;
      end
      if (press && full)
        overflow <= 1'b1;
      count <= count + {3'd0, push} - {3'd0, pop};

      if (pop) begin              // the head stays as it is while key_valid falls
        key_valid <= 1'b0;
        head_ok   <= 1'b0;
        rp        <= rp + 3'd1;
      end else if (!head_ok) begin
        if (count != 4'd0) begin
          head    <= mem[rp];
          head_ok <= 1'b1;
        end
      end else
        key_valid <= 1'b1;        // a clock after the head
    end
  end

  // ---- the key's kind and value ------------------------------------------------
  reg [7:0] kv;
  always @* begin
    case (head)
      // column 0             column 1              column 2              column 3
      5'd0:  kv = 8'h17;      5'd4:  kv = 8'h18;    5'd8:  kv = 8'h19;    5'd12: kv = 8'h24;   // 7 8 9 /
      5'd1:  kv = 8'h14;      5'd5:  kv = 8'h15;    5'd9:  kv = 8'h16;    5'd13: kv = 8'h23;   // 4 5 6 x
      5'd2:  kv = 8'h11;      5'd6:  kv = 8'h12;    5'd10: kv = 8'h13;    5'd14: kv = 8'h22;   // 1 2 3 -
      5'd3:  kv = 8'h10;      5'd7:  kv = 8'h33;    5'd11: kv = 8'h31;    5'd15: kv = 8'h21;   // 0 . = +
      // column 4             column 5              column 6              column 7
      5'd16: kv = 8'h32;      5'd20: kv = 8'h4A;    5'd24: kv = 8'h4B;    5'd28: kv = 8'h4C;   // C A B C
      5'd17: kv = 8'h34;      5'd21: kv = 8'h4D;    5'd25: kv = 8'h4E;    5'd29: kv = 8'h4F;   // +/- D E F
      5'd18: kv = 8'h35;      5'd22: kv = 8'h51;    5'd26: kv = 8'h52;    5'd30: kv = 8'h53;   // root F1 F2 F3
      5'd19: kv = 8'h36;      5'd23: kv = 8'h54;    5'd27: kv = 8'h55;    5'd31: kv = 8'h56;   // % F4 F5 F6
    endcase
  end
  assign key_kind  = kv[7:4];
  assign key_value = kv[3:0];
endmodule
