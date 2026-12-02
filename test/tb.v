`default_nettype none
`timescale 1ns / 1ps

/* The MicroComputer with models of the SPI flash and the two MAX7301 port expanders on its bidirectional pins. */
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
  wire expa_csn = uio_oe[6] ? uio_out[6] : 1'b1;
  wire expb_csn = uio_oe[7] ? uio_out[7] : 1'b1;
  wire expa_dout, expb_dout;
  reg  [27:0] exp_in;           // the pins P4..P31 of the input expander
  reg  use_pmod;                // 1: uio[4] comes from pmod_io instead of the model
  wire pmod_dout;
  assign uio_in = {3'b111, use_pmod ? pmod_dout : expb_dout, 1'b1, flash_miso, 2'b11};

  max7301_model expa (.csn(expa_csn), .sck(flash_sck), .din(flash_mosi), .dout(expa_dout), .pins(28'd0));
  max7301_model expb (.csn(expb_csn), .sck(flash_sck), .din(flash_mosi), .dout(expb_dout), .pins(exp_in));

  spiflash_model flash (.csn(flash_csn), .sck(flash_sck), .mosi(flash_mosi), .miso(flash_miso));

  // The Pmod FPGA's expanders (pmod/max7301_emu.v) hear the same frames as the models and must
  // agree with them: DOUT at every rising edge of SCK in a frame, and the registers whenever the
  // flash is selected again.
  wire emua_dout, emub_dout;
  wire [31:4] emua_out, emua_oe, emua_pu, emub_out, emub_oe, emub_pu;
  max7301_emu emua (.csn(expa_csn), .sck(flash_sck), .din(flash_mosi), .dout(emua_dout),
                    .pin_in(28'd0), .pin_out(emua_out), .pin_oe(emua_oe), .pin_pu(emua_pu), .f_read(), .f_addr());
  max7301_emu emub (.csn(expb_csn), .sck(flash_sck), .din(flash_mosi), .dout(emub_dout),
                    .pin_in(exp_in), .pin_out(emub_out), .pin_oe(emub_oe), .pin_pu(emub_pu), .f_read(), .f_addr());
  // and the two halves pmod_io uses: outputs only, inputs only (whose DOUT has only the data)
  wire emuaf_dout, emubf_dout;
  wire [31:4] emuaf_out, emuaf_oe, emuaf_pu, emubf_out, emubf_oe, emubf_pu;
  max7301_emu #(.MODE(1)) emuaf (.csn(expa_csn), .sck(flash_sck), .din(flash_mosi), .dout(emuaf_dout),
                    .pin_in(28'd0), .pin_out(emuaf_out), .pin_oe(emuaf_oe), .pin_pu(emuaf_pu), .f_read(), .f_addr());
  max7301_emu #(.MODE(2)) emubf (.csn(expb_csn), .sck(flash_sck), .din(flash_mosi), .dout(emubf_dout),
                    .pin_in(exp_in), .pin_out(emubf_out), .pin_oe(emubf_oe), .pin_pu(emubf_pu), .f_read(), .f_addr());
  integer emu_bad, emu_checks;
  initial begin emu_bad = 0; emu_checks = 0; use_pmod = 1'b0; end
  always @(posedge flash_sck) begin
    if (expa_csn === 1'b0) begin emu_checks = emu_checks + 1; if (emua_dout !== expa.dout) emu_bad = emu_bad + 1; end
    if (expb_csn === 1'b0) begin emu_checks = emu_checks + 1; if (emub_dout !== expb.dout) emu_bad = emu_bad + 1; end
    if (expb_csn === 1'b0 && emub.cnt >= 4'd8 && emub.hold[15]) begin      // the data of a read
      emu_checks = emu_checks + 1; if (emubf_dout !== expb.dout) emu_bad = emu_bad + 1;
    end
  end
  integer q;
  always @(negedge flash_csn) if (rst_n === 1'b1) begin
    emu_checks = emu_checks + 1;
    if (emua.run !== expa.conf[0] || emua.cfg !== expa.cfg || emua.latch !== expa.latch[31:4]) emu_bad = emu_bad + 1;
    if (emub.run !== expb.conf[0] || emub.cfg !== expb.cfg || emub.latch !== expb.latch[31:4]) emu_bad = emu_bad + 1;
    if (emuaf.latch !== expa.latch[31:4] || emuaf_oe !== emua_oe || emuaf_out !== emua_out) emu_bad = emu_bad + 1;
    if (emubf_oe !== emub_oe || emubf_pu !== emub_pu) emu_bad = emu_bad + 1;
    for (q = 0; q < 28; q = q + 1) begin
      if (emua_oe[q+4] ? (expa.drive[q] !== emua_out[q+4]) : (expa.drive[q] !== 1'bz)) emu_bad = emu_bad + 1;
      if (emub_oe[q+4] ? (expb.drive[q] !== emub_out[q+4]) : (expb.drive[q] !== 1'bz)) emu_bad = emu_bad + 1;
    end
  end

  // The whole of the Pmod FPGA's I/O (pmod/pmod_io.v) on the same pins, with the host's two wires.
  reg  hclk, hdat;              // the host's side (hdat: 1 also lets go of the wire)
  wire pmod_hdat_o, pmod_hdat_oe;
  wire hdat_wire = pmod_hdat_oe ? pmod_hdat_o : hdat;
  initial begin hclk = 1'b1; hdat = 1'b1; end
  pmod_io #(.SCAN_DIV(8)) pmod (.clk(clk), .kb_col_n(), .kb_row_n(4'hF), .sck(flash_sck), .mosi(flash_mosi), .csn_a(expa_csn), .csn_b(expb_csn), .dout_b(pmod_dout),
                .hclk(hclk), .hdat_i(hdat_wire), .hdat_o(pmod_hdat_o), .hdat_oe(pmod_hdat_oe));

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

// A MAX7301 (the 28-port one, P4..P31) as its data sheet describes it: DIN is shifted in on the
// rising edge of SCLK while CS is low, DOUT is the bit shifted in 15.5 clocks before, the frame is
// executed when CS rises, and a read loads the register into D7..D0 for the next frame.  After
// power-up the ports are inputs and the chip is in shutdown, where every port is an input and
// the pull-ups are off.
module max7301_model (
    input  wire        csn,
    input  wire        sck,
    input  wire        din,
    output reg         dout,
    input  wire [27:0] pins
);
  reg [15:0] sr;
  reg [7:0]  conf;              // register 0x04
  reg [55:0] cfg;               // registers 0x09..0x0F: two bits a port, P4 first
  reg [31:0] latch;             // the output latches, bit p = port p
  integer    bits, errors, frames, k, p;
  reg [7:0]  rd;

  initial begin conf = 8'h00; cfg = {28{2'b10}}; latch = 32'd0; errors = 0; frames = 0; bits = 0; dout = 1'b0; sr = 16'd0; end

  function is_out(input integer port);
    is_out = conf[0] && port >= 4 && port <= 31 && cfg[2 * (port - 4) +: 2] == 2'b01;
  endfunction
  // what the outside sees on the 28 pins: z for an input
  wire [27:0] drive;
  genvar g;
  generate for (g = 4; g < 32; g = g + 1) begin : g_p
    assign drive[g - 4] = (conf[0] && cfg[2 * (g - 4) +: 2] == 2'b01) ? latch[g] : 1'bz;
  end endgenerate

  always @(negedge csn) bits = 0;
  always @(posedge sck) if (!csn) begin sr = {sr[14:0], din}; bits = bits + 1; end
  always @(negedge sck) if (!csn) dout <= sr[15];
  always @(posedge csn) if (bits != 0) begin      // (not the pin settling at the start)
    frames = frames + 1;
    if (bits != 16) errors = errors + 1;
    bits = 0;
    if (sr[15]) begin
      rd = 8'h00;
      if (sr[14:8] == 7'h04) rd = conf;
      else if (sr[14:8] >= 7'h09 && sr[14:8] <= 7'h0F) rd = cfg[8 * (sr[14:8] - 7'h09) +: 8];
      else if (sr[14:8] >= 7'h40 && sr[14:8] <= 7'h5F)
        for (k = 0; k < 8; k = k + 1) begin
          p = sr[14:8] - 7'h40 + k;
          if (p >= 4 && p <= 31) rd[k] = is_out(p) ? latch[p] : pins[p - 4];
        end
      else if (sr[14:8] != 7'h00) errors = errors + 1;
      sr[7:0] = rd;
    end else begin
      if (sr[14:8] == 7'h04) conf = sr[7:0];
      else if (sr[14:8] >= 7'h09 && sr[14:8] <= 7'h0F) cfg[8 * (sr[14:8] - 7'h09) +: 8] = sr[7:0];
      else if (sr[14:8] >= 7'h40 && sr[14:8] <= 7'h5F)
        for (k = 0; k < 8; k = k + 1) begin
          p = sr[14:8] - 7'h40 + k;
          if (p >= 4 && p <= 31) latch[p] = sr[k];
        end
      else if (sr[14:8] != 7'h00) errors = errors + 1;
    end
  end
endmodule
