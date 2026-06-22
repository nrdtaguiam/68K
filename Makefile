# Master Makefile for m68k_microcoded_core
# Supports running from Windows Host (via WSL) or natively inside WSL.

ifeq ($(OS),Windows_NT)
    WSL = wsl
else
    WSL =
endif

.PHONY: all sim synth layout clean

all: sim synth layout

sim:
	$(WSL) iverilog -o tb_m68k.vvp -Isrc src/m68k_core.v tb/tb_m68k.v
	$(WSL) vvp tb_m68k.vvp

synth:
	$(WSL) yosys -s layout/synth_m68k.ys

layout:
	$(WSL) python3 layout/generate_m68k_layout.py synth_output_m68k.v layout/floorplan_m68k.cfg layout/m68k_core.gds layout/m68k_core.def

clean:
	$(WSL) rm -f tb_m68k.vvp simulation.vcd synth_output_m68k.v synth_report_m68k.txt layout/m68k_core.gds layout/m68k_core.def
