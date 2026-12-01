# The MicroComputer on the Tiny Tapeout FPGA breakout (iCE40UP5K, FabricFox pinout):
#   make                 build/tt_um_pettit_microcomputer.bin   (yosys, nextpnr-ice40, icepack: OSS CAD Suite on the PATH)
#   make upload          copy it to the board's /bitstreams (mpremote, PORT=/dev/cu.usbmodem...)
# The chip's 256 nibbles of memory are latches; here they are flip-flops
# (microcomputer_ram_ff.v, chosen by the FPGA define).
NAME = tt_um_pettit_microcomputer
SRC  = ../src/$(NAME).v ../src/microcpu_core.v microcomputer_ram_ff.v
FREQ ?= 10
PORT ?= auto
B = build
all: $(B)/$(NAME).bin
$(B)/$(NAME).bin: tt_fpga_top.v $(SRC) tt_fpga_fabricfoxv2.pcf
	mkdir -p $(B)
	yosys -q -l $(B)/01-synth.log -DSYNTH -DFPGA -p 'read_verilog tt_fpga_top.v $(SRC); synth_ice40 -top tt_fpga_top -json $(B)/$(NAME).json'
	nextpnr-ice40 -q -l $(B)/02-nextpnr.log --pcf-allow-unconstrained --seed 10 --freq $(FREQ) --package sg48 --up5k --asc $(B)/$(NAME).asc --pcf tt_fpga_fabricfoxv2.pcf --json $(B)/$(NAME).json
	icepack $(B)/$(NAME).asc $@
upload: $(B)/$(NAME).bin
	mpremote connect $(PORT) cp $< :/bitstreams/$(NAME).bin
clean:
	rm -rf $(B)
