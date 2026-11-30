# Standalone PE synthesis; run from unoptimized_verilog/synth_pe.
SHELL := /bin/bash
VG ?= ivd-gv
DC ?= dc_shell-t
VARIANT ?= reuse
BASELINE_REF ?= e21c347
PE_FILE ?= ../logical/processing_element.sv
PE_COUNT ?= 16
CLK_PERIOD ?= 1.4
INPUT_DELAY ?= 0.2
OUTPUT_DELAY ?= 0.2
CORES ?= 2
RUN_NAME ?= $(VARIANT)_$(CLK_PERIOD)ns
RUN_DIR := $(abspath runs/$(RUN_NAME))
LIB_DIR := $(abspath ../synth/lib)

export PE_LIB_DIR := $(LIB_DIR)
export PE_CLK_PERIOD := $(CLK_PERIOD)
export PE_INPUT_DELAY := $(INPUT_DELAY)
export PE_OUTPUT_DELAY := $(OUTPUT_DELAY)
export PE_CORES := $(CORES)

.PHONY: synthesize
synthesize:
	@set -euo pipefail; \
	case "$(VARIANT)" in baseline|reuse) ;; *) echo 'VARIANT must be baseline or reuse'; exit 1;; esac; \
	test -f "$(LIB_DIR)/NangateOpenCellLibrary.db"; \
	if [[ -e "$(RUN_DIR)" ]]; then echo 'Run already exists; choose a new RUN_NAME.'; exit 1; fi; \
	mkdir -p "$(RUN_DIR)"; \
	if [[ "$(VARIANT)" == baseline ]]; then \
	  git show "$(BASELINE_REF):unoptimized_verilog/logical/processing_element.sv" > "$(RUN_DIR)/processing_element.sv"; \
	else \
	  cp "$(PE_FILE)" "$(RUN_DIR)/processing_element.sv"; \
	fi; \
	cp dc_synth_pe.tcl "$(RUN_DIR)/"; \
	{ printf '%s\n' 'VARIANT=$(VARIANT)' 'BASELINE_REF=$(BASELINE_REF)' 'PE_FILE=$(PE_FILE)' 'CLK_PERIOD=$(CLK_PERIOD)' 'INPUT_DELAY=$(INPUT_DELAY)' 'OUTPUT_DELAY=$(OUTPUT_DELAY)' 'PE_COUNT=$(PE_COUNT)' 'CORES=$(CORES)' 'LIB_DIR=$(LIB_DIR)'; git rev-parse HEAD; } > "$(RUN_DIR)/manifest.txt"; \
	cd "$(RUN_DIR)"; \
	$(VG) --out defines.sv --pe_count $(PE_COUNT); \
	$(DC) -64bit -x 'source -echo -verbose dc_synth_pe.tcl' 2>&1 | tee compile.log; \
	if grep -nE '^[[:space:]]*Error:|\(SEC-50\)' compile.log; then echo 'DC reported errors; do not use these reports.'; exit 1; fi; \
	test -s netlist/pe.mapped.v; \
	awk '/Total cell area:/ { if ($$NF+0 > 0) ok=1 } END { exit !ok }' reports/area_report || { echo 'Missing or zero mapped area; invalid run.'; exit 1; }; \
	if grep -Eq 'GTECH_|SEQGEN' netlist/pe.mapped.v || grep -q 'contains unmapped components' compile.log; then echo 'Unmapped components detected; inspect the log.'; exit 1; fi; \
	{ printf 'Clock period: %s ns\n' '$(CLK_PERIOD)'; grep 'Total cell area' reports/area_report; grep -E 'Net Switching Power|Cell Leakage Power' reports/power_report; grep 'slack' reports/timing_report_maxsm; } | tee results.txt
