SHELL := /bin/bash
PE_COUNT ?= 86
CLK_PERIOD ?= 0.8
TARGET_AREA ?= 1000000
CORES ?= 8
EQ_LOG_DIR ?= $(CURDIR)/equivalence_testing/logs/main_$(PE_COUNT)

.PHONY: generate_submission synthesize equivalence results

generate_submission:
	zip -r assignment2.zip unoptimized_verilog/logical unoptimized_verilog/synth/compile.log

synthesize:
	$(MAKE) -C unoptimized_verilog/synth synthesize PE_COUNT=$(PE_COUNT) CLK_PERIOD=$(CLK_PERIOD) TARGET_AREA=$(TARGET_AREA) CORES=$(CORES)

equivalence:
	@test -x equivalence_testing/check_results.sh || { echo 'Run: chmod u+x equivalence_testing/check_results.sh' >&2; exit 1; }
	@mkdir -p "$(EQ_LOG_DIR)"
	@test ! -e "$(EQ_LOG_DIR)/run_config.txt" || { echo 'Choose a new EQ_LOG_DIR to retain existing results.' >&2; exit 1; }
	@set -euo pipefail; \
	  make -C equivalence_testing hw PE_COUNT=$(PE_COUNT) 2>&1 | tee "$(EQ_LOG_DIR)/build.log"; \
	  for mode in int8 int16 int32; do \
	    log="$(EQ_LOG_DIR)/$$mode.log"; \
	    make -C equivalence_testing "$${mode}_run" PE_COUNT=$(PE_COUNT) DUMP=0 2>&1 | tee "$$log"; \
	    grep -q 'Test PASSED' "$$log"; \
	    if grep -Eq 'Test FAILED|ERROR: Timeout' "$$log"; then exit 1; fi; \
	  done; \
	  printf 'PE_COUNT=%s\nRTL_SIM=vcs\n' "$(PE_COUNT)" > "$(EQ_LOG_DIR)/run_config.txt"

results:
	$(MAKE) -C unoptimized_verilog/synth results
