# =========================================================
# Shared Dual-Simulator Build System
# =========================================================

# Allow the local Makefile to override these variables, but set defaults
INCDIRS ?= +incdir+rtl
SIM     ?= vsim
FILELIST ?= rtl.f

# Automatically discover all testbenches in the local tb/ folder
TESTBENCHES = $(patsubst tb/%.sv,%,$(wildcard tb/*_tb.sv))

# Find where THIS common.mk file is located so we can find the scripts
BUILD_TOOLS_DIR := $(dir $(lastword $(MAKEFILE_LIST)))

VERILATOR_JOBS ?= 4
WAVES          ?= 0
SIM_ARGS       ?=
VERILATOR_FLAGS = --binary -j $(VERILATOR_JOBS) --timing $(if $(filter 1,$(WAVES)),--trace) -Wall -Wno-fatal

# =====================
# STANDARD TARGETS
# =====================
all: run_all

.PHONY: run_all clean run_%

# Generate the flat filelist using the central script
build.f: $(FILELIST)
	@echo "=== Flattening hierarchical filelists ==="
	python3 $(BUILD_TOOLS_DIR)/scripts/flatten_f.py $(FILELIST) > build.f

run_all: build.f
	@for tb in $(TESTBENCHES); do \
		$(MAKE) run_$$tb SIM=$(SIM); \
	done

run_%: build.f
	@echo "=== Running $* with $(SIM) (WAVES=$(WAVES)) ==="
ifeq ($(SIM), verilator)
	verilator --version
ifeq ($(WAVES), 1)
	@printf 'module __vcd_dumper; initial begin $$dumpfile("%s.vcd"); $$dumpvars(0, %s); end endmodule\nbind %s __vcd_dumper u___vcd_dumper();\n' "$*" "$*" "$*" > __vcd_dump_$*.sv
	verilator $(VERILATOR_FLAGS) $(INCDIRS) --top-module $* -f build.f tb/$*.sv __vcd_dump_$*.sv
	@rm -f __vcd_dump_$*.sv
else
	verilator $(VERILATOR_FLAGS) $(INCDIRS) --top-module $* -f build.f tb/$*.sv
endif
	bash -c "set -o pipefail; ./obj_dir/V$* $(SIM_ARGS) 2>&1 | tee $*.log"
else
	vlib work
	vlog -work work -sv $(INCDIRS) -f build.f tb/$*.sv

	@rm -f run_$*.macro
ifeq ($(WAVES), 1)
	@echo 'vcd file "$*.vcd"' >> run_$*.macro
	@echo 'vcd add -r /$*/*' >> run_$*.macro
endif
	@echo 'run -all' >> run_$*.macro
	@echo 'quit' >> run_$*.macro
	vsim -c -do run_$*.macro work.$* $(SIM_ARGS) -l $*.log
	@rm -f run_$*.macro
endif

# =====================
# SYNTHESIS TARGETS
# =====================
TOP_MODULE ?= $(basename $(notdir $(shell grep -v '^\s*\#' $(FILELIST) | grep -v '^\s*$$' | grep -v '^-' | tail -1)))
SYNTH_OUTDIR ?= ./synth/metrics/
SYNTH_LOGDIR ?= ./synth/build/logs/

.PHONY: synth

# Run all synthesis targets
synth: synth_fpga synth_asic

.PHONY: get_sky130
get_sky130:
	@bash $(BUILD_TOOLS_DIR)/scripts/get_sky130.sh

# Individual synthesis targets
synth_fpga: build.f
	@echo "=== Running Yosys Synthesis (fpga) for $(TOP_MODULE) ==="
	python3 $(BUILD_TOOLS_DIR)/scripts/synth_metrics.py --top $(TOP_MODULE) --run fpga --outdir $(SYNTH_OUTDIR) --logdir $(SYNTH_LOGDIR)

synth_asic: build.f get_sky130
	@echo "=== Running Yosys Synthesis (asic) for $(TOP_MODULE) ==="
	python3 $(BUILD_TOOLS_DIR)/scripts/synth_metrics.py --top $(TOP_MODULE) --run asic --outdir $(SYNTH_OUTDIR) --logdir $(SYNTH_LOGDIR)

# Allow for custom cleanup in separate repos
EXTRA_CLEAN ?=

clean:
	rm -rf work *.vcd transcript vsim.wlf run_*.macro __vcd_dump_*.sv *.log obj_dir build.f metrics.ys $(SYNTH_LOGDIR)/metrics-*.log $(EXTRA_CLEAN)
