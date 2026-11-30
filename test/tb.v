`default_nettype none
`timescale 1ns / 1ps

/* The MicroComputer with a model of the SPI flash on its bidirectional pins. */
module tb ();

  initial begin
    $dumpfile("tb.fst");
    $dumpvars(1, tb);
    #1;
  end

  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  wire [7:0] uio_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
`ifdef GL_TEST
  wire VPWR = 1'b1;
  wire VGND = 1'b0;
`endif

  tt_um_pettit_microcomputer user_project (
`ifdef GL_TEST
      .VPWR(VPWR),
      .VGND(VGND),
`endif
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (ena),
      .clk    (clk),
      .rst_n  (rst_n)
  );

  // the pins with their pull-ups, as the flash sees them
  wire flash_csn  = uio_oe[0] ? uio_out[0] : 1'b1;
  wire flash_mosi = uio_oe[1] ? uio_out[1] : 1'b1;
  wire flash_sck  = uio_oe[3] ? uio_out[3] : 1'b0;
  wire flash_miso;
  assign uio_in = {5'b11111, flash_miso, 2'b11};

  spiflash_model flash (.csn(flash_csn), .sck(flash_sck), .mosi(flash_mosi), .miso(flash_miso));

endmodule

// A flash that knows the read command (03h).  Setting `sel` loads roms/rom_<sel>.hex.
module spiflash_model (
    input  wire csn,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
  reg [7:0]  mem [0:131071];
  reg [31:0] cmd;
  reg [23:0] last_addr;         // the address of the last read command
  reg [23:0] word_addr;         // the address of the last 16 bits read
  integer    words;             // how many
  integer    cmds;              // read commands
  integer    cnt, errors;
  integer    sel;
  reg [1023:0] name;
  integer k;

  initial begin errors = 0; words = 0; cmds = 0; word_addr = 0; cnt = 0; miso = 1'b1; sel = -1; last_addr = 0; for (k = 0; k < 131072; k = k + 1) mem[k] = 8'hFF; end
  always @(sel) if (sel >= 0) begin
    $sformat(name, "roms/rom_%0d.hex", sel);
    $readmemh(name, mem);
  end

  always @(negedge csn) cnt = 0;
  always @(posedge sck) if (!csn) begin
    if (cnt < 32) cmd = {cmd[30:0], mosi};
    cnt = cnt + 1;
    if (cnt == 32) begin
      last_addr = cmd[23:0]; cmds = cmds + 1;
      if (cmd[31:24] != 8'h03) errors = errors + 1;
    end
    if (cnt > 32 && ((cnt - 32) & 15) == 0) begin
      word_addr = last_addr + ((cnt - 32) >> 3) - 2;
      words = words + 1;
    end
  end
  wire [23:0] byte_addr = last_addr + ((cnt - 32) >> 3);
  always @(negedge sck) if (!csn && cnt >= 32)
    miso <= mem[byte_addr[16:0]][7 - ((cnt - 32) & 7)];
endmodule
