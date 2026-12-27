SRC = $(wildcard rtl/*.v rtl/mbist/*.v tb/*.v)

.PHONY: test synth clean

# Needs Verilator 5
test:
	verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -O3 \
	    --top-module tb_jtag --Mdir build/sim $(SRC)
	./build/sim/Vtb_jtag

synth:
	mkdir -p build
	yosys -s scripts/synth.ys
	cat build/area.txt

clean:
	rm -rf build
