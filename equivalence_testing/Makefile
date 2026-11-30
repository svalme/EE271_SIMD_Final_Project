.PHONY: int8_test int16_test int32_test hw int8_run int16_run int32_run sweep synth_defines debug clean

# =============================================================================
# Usage
#   make int8_test                      same as before (16 PEs, waveform dump on)
#   make int8_test PE_COUNT=64          one test at another PE count
#   make sweep                          int8/16/32 at each count in PE_LIST, no dumps
#   make sweep PE_LIST="32 64 128"      choose the counts to sweep
#   make synth_defines PE_COUNT=64      regenerate the synthesis defines.sv for 64 PEs
# Sweep results: sweep_results.txt (summary) and logs/<test>_pe<N>.log (full logs)
# =============================================================================

# Default Variables
TB_NAME:=top
TIMEOUT:=10000000
VERILOG_DIR=unoptimized_verilog
OUTPUT_FILE=result.bits

# PE count and sweep settings
PE_COUNT ?= 16
PE_LIST  ?= 16 32 64
DUMP     ?= 1
DUMP_FLAG = $(if $(filter 0,$(DUMP)),+NODUMP,)
SYNTH_DEFINES ?= ../$(VERILOG_DIR)/synth/defines.sv

# Compiler Defines
CC=ivd-cc
MG=ivd-mg
AS=ivd-as
VG=ivd-gv
SIM=ivd-sim
SW_DIR=software

# VCS Compile Options
VCS = vcs
VCS_FLAGS= -sverilog -full64 -timescale=1ns/1ps -debug
VCS_GEN_FILES=simv simv.daidir DVEfiles csrc ucli.key vcdplus.vpd

# Directories/Files
SOFTWARE_DIR=software
MATRIX=matrix.npy
VECTOR=vector.npy
INSTRUCTIONS=inst.bits
ASM_FILE=mat_mul.asm
MEM0_CONFIG=mem0.bits
MEM1_CONFIG=mem1.bits

# -----------------------------------------------------------------------------
# Reusable recipe pieces
# -----------------------------------------------------------------------------

# Generate the matrix/vector and compile the program: $(1) = mode, $(2) = size
define SOFTWARE
	mkdir -p $(SOFTWARE_DIR)
	cd $(SOFTWARE_DIR) && $(MG) $(2) $(2) -5 5 --out $(MATRIX) --seed     0
	cd $(SOFTWARE_DIR) && $(MG) $(2)    1 -5 5 --out $(VECTOR) --seed 12345
	cd $(SOFTWARE_DIR) && $(CC) $(MATRIX) $(VECTOR) $(1) --out_mem0 $(MEM0_CONFIG) --out_mem1 $(MEM1_CONFIG) --out_asm $(ASM_FILE) --pe_count $(PE_COUNT)
	cd $(SOFTWARE_DIR) && $(AS) $(ASM_FILE) --out $(INSTRUCTIONS)
endef

# Reference sim, hardware sim, and result check
define SIMULATE
	$(SIM) --instruction_bits ./$(SOFTWARE_DIR)/$(INSTRUCTIONS) --mem0_bits ./$(SOFTWARE_DIR)/$(MEM0_CONFIG) --mem1_bits ./$(SOFTWARE_DIR)/$(MEM1_CONFIG) --pe_count $(PE_COUNT)
	export num_insts=$$( echo $$(( $$(wc -l < ./software/mat_mul.asm) + 1 )) ); \
	./simv +INST_COUNT=$$num_insts +INST_FILE=./$(SOFTWARE_DIR)/$(INSTRUCTIONS) +MEM0_FILE=./$(SOFTWARE_DIR)/$(MEM0_CONFIG) +MEM1_FILE=./$(SOFTWARE_DIR)/$(MEM1_CONFIG) +TIMEOUT=$(TIMEOUT) +OUTPUT_FILE=$(OUTPUT_FILE) $(DUMP_FLAG)
	./check_results.sh result.bits out.bits
endef

# -----------------------------------------------------------------------------
# Hardware build (only depends on the PE count, so a sweep builds it once per N)
# -----------------------------------------------------------------------------
hw:
	$(VG) --out ./testbench/defines.sv --pe_count $(PE_COUNT)
	sed 's/VERILOG_DIR/$(VERILOG_DIR)/g' ./testbench/tb_top.f > ./testbench/tb_top_tmp.f
	$(VCS) $(VCS_FLAGS) -f ./testbench/tb_top_tmp.f -top tb_top
	rm ./testbench/tb_top_tmp.f

# -----------------------------------------------------------------------------
# Run a test on the hardware that is already built
# -----------------------------------------------------------------------------
int8_run:
	$(call SOFTWARE,INT8,1024)
	$(call SIMULATE)

int16_run:
	$(call SOFTWARE,INT16,512)
	$(call SIMULATE)

int32_run:
	$(call SOFTWARE,INT32,256)
	$(call SIMULATE)

# -----------------------------------------------------------------------------
# Original targets: build the hardware, then run the test
# -----------------------------------------------------------------------------
int8_test:
	$(MAKE) --no-print-directory hw       PE_COUNT=$(PE_COUNT)
	$(MAKE) --no-print-directory int8_run PE_COUNT=$(PE_COUNT) DUMP=$(DUMP)

int16_test:
	$(MAKE) --no-print-directory hw        PE_COUNT=$(PE_COUNT)
	$(MAKE) --no-print-directory int16_run PE_COUNT=$(PE_COUNT) DUMP=$(DUMP)

int32_test:
	$(MAKE) --no-print-directory hw        PE_COUNT=$(PE_COUNT)
	$(MAKE) --no-print-directory int32_run PE_COUNT=$(PE_COUNT) DUMP=$(DUMP)

# -----------------------------------------------------------------------------
# Sweep: for each N, build once, run all three tests without waveform dumps,
# and collect pass/fail and cycle counts.
# -----------------------------------------------------------------------------
sweep:
	@mkdir -p logs
	@echo "PEs   test   result  cycles" > sweep_results.txt
	@for n in $(PE_LIST); do \
	  echo "=== PE_COUNT=$$n: building hardware ==="; \
	  if ! $(MAKE) --no-print-directory hw PE_COUNT=$$n > logs/hw_pe$$n.log 2>&1; then \
	    echo "$$n     build  FAIL    -  (see logs/hw_pe$$n.log)" >> sweep_results.txt; continue; \
	  fi; \
	  total=0; \
	  for t in int8 int16 int32; do \
	    echo "=== PE_COUNT=$$n: $$t ==="; \
	    log=logs/$${t}_pe$$n.log; \
	    $(MAKE) --no-print-directory $${t}_run PE_COUNT=$$n DUMP=0 > $$log 2>&1; \
	    if grep -q "Test PASSED" $$log; then res=PASS; else res=FAIL; fi; \
	    cyc=$$(grep -o "took [0-9]* clock cycles" $$log | awk '{print $$2}'); \
	    [ -z "$$cyc" ] && cyc=0; \
	    total=$$((total + cyc)); \
	    printf "%-5s %-6s %-7s %s\n" $$n $$t $$res $$cyc >> sweep_results.txt; \
	  done; \
	  printf "%-5s %-6s %-7s %s\n" $$n TOTAL "" $$total >> sweep_results.txt; \
	done
	@echo; cat sweep_results.txt

# -----------------------------------------------------------------------------
# Synthesis defines for the chosen PE count (check the synth flow does not
# regenerate defines.sv itself and overwrite this)
# -----------------------------------------------------------------------------
synth_defines:
	$(VG) --out $(SYNTH_DEFINES) --pe_count $(PE_COUNT)
	@grep -i "PE_COUNT" $(SYNTH_DEFINES)

debug:
	dve -vpd vcdplus.vpd -full64

clean:
	rm -rf $(VCS_GEN_FILES)
	rm -rf $(SW_DIR)
	rm -f  ./testbench/defines.sv
	rm -f  ./*.bits
	rm -rf logs sweep_results.txt