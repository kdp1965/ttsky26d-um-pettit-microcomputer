# The MicroComputer on the Tiny Tapeout FPGA breakout (iCE40UP5K, FabricFox pinout):
#   make                 build/tt_um_pettit_microcomputer.bin   (yosys, nextpnr-ice40, icepack: OSS CAD Suite on the PATH)
#   make pmod            build/tt_um_pettit_microcomputer_pmod.bin: with the Pmod's I/O (../pmod) in the same FPGA
#   make upload          copy them to the board's /bitstreams (mpremote, PORT=/dev/cu.usbmodem...)
# The chip's 256 nibbles of memory are latches; here they are flip-flops
# (microcomputer_ram_ff.v, chosen by the FPGA define).
NAME = tt_um_pettit_microcomputer
SRC  = ../src/$(NAME).v ../src/microcpu_core.v microcomputer_ram_ff.v
PMOD = ../pmod/pmod_io.v ../pmod/pmod_host_link.v ../pmod/max7301_emu.v ../pmod/pmod_keyboard.v
FREQ ?= 10
PORT ?= auto
B = build
PNR = nextpnr-ice40 -q --pcf-allow-unconstrained --seed 10 --freq $(FREQ) --package sg48 --up5k --pcf tt_fpga_fabricfoxv2.pcf
all: $(B)/$(NAME).bin
pmod: $(B)/$(NAME)_pmod.bin
$(B)/$(NAME).bin: tt_fpga_top.v $(SRC) tt_fpga_fabricfoxv2.pcf
	mkdir -p $(B)
	yosys -q -l $(B)/01-synth.log -DSYNTH -DFPGA -p 'read_verilog tt_fpga_top.v $(SRC); synth_ice40 -top tt_fpga_top -json $(B)/$(NAME).json'
	$(PNR) -l $(B)/02-nextpnr.log --asc $(B)/$(NAME).asc --json $(B)/$(NAME).json
	icepack $(B)/$(NAME).asc $@
$(B)/$(NAME)_pmod.bin: tt_fpga_top_pmod.v $(SRC) $(PMOD) tt_fpga_fabricfoxv2.pcf
	mkdir -p $(B)
	yosys -q -l $(B)/01-synth_pmod.log -DSYNTH -DFPGA -p 'read_verilog tt_fpga_top_pmod.v $(SRC) $(PMOD); synth_ice40 -top tt_fpga_top -json $(B)/$(NAME)_pmod.json'
	$(PNR) -l $(B)/02-nextpnr_pmod.log --asc $(B)/$(NAME)_pmod.asc --json $(B)/$(NAME)_pmod.json
	icepack $(B)/$(NAME)_pmod.asc $@
upload:
	for f in $(B)/*.bin; do mpremote connect $(PORT) cp $$f :/bitstreams/; done
clean:
	rm -f $(B)/*
