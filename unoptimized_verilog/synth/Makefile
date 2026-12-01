SHELL := /bin/bash
VG ?= ivd-gv
DC ?= dc_shell-t

PE_COUNT ?= 86
CLK_PERIOD ?= 0.82
TARGET_AREA ?= 1000000
CORES ?= 8

.PHONY: synthesize results clean

synthesize:
	@for f in compile.log results.txt run_config.txt reports netlist; do \
		if [[ -e $$f ]]; then echo "Existing synthesis artifact $$f. Use a fresh worktree or archive it before running." >&2; exit 1; fi; \
	done
	@[[ "$(PE_COUNT)" =~ ^[1-9][0-9]*$$ && "$(CLK_PERIOD)" =~ ^[0-9]+([.][0-9]+)?$$ && \
	   "$(TARGET_AREA)" =~ ^[1-9][0-9]*$$ && "$(CORES)" =~ ^[1-9][0-9]*$$ ]]
	$(VG) --out defines.sv --pe_count $(PE_COUNT)
	@printf '%s\n' ARCHITECTURE=NWB_ABCE PE_COUNT=$(PE_COUNT) CLK_PERIOD=$(CLK_PERIOD) TARGET_AREA=$(TARGET_AREA) CORES=$(CORES) > run_config.txt
	@set -o pipefail; \
	  $(DC) -64bit -x 'set DESIGN_TARGET top; set PE_COUNT $(PE_COUNT); set CLK_PERIOD $(CLK_PERIOD); set TARGET_AREA $(TARGET_AREA); set CORES $(CORES); source -echo -verbose dc_synth.tcl' 2>&1 | tee compile.log; \
	  dc_status=$$?; printf 'DC_EXIT_STATUS=%s\n' "$$dc_status" >> run_config.txt; \
	  status=0; \
	  if (( dc_status != 0 )) || ! grep -Fxq '=== NWB_ABCE SYNTHESIS COMPLETE ===' compile.log || \
	     grep -Eq '^ *Error:|\(SEC-50\)|contains unmapped components' compile.log || \
	     grep -Eq '^check_error_return=[1-9][0-9]*$$' reports/error_checking_report || \
	     grep -Eq 'GTECH_|SEQGEN' netlist/top.mapped.v; then status=1; fi; \
	  { cat run_config.txt; \
	    for f in area_report area_report_hier power_report timing_report_maxsm timing_report_minsm \
	             timing_top20 timing_hold precise_slack qor_report constraint_violators \
	             control_registers error_checking_report; do \
	      if [[ ! -s reports/$$f ]]; then echo "Missing report: reports/$$f"; status=1; fi; \
	    done; \
	    for ext in v ddc sdc; do \
	      if [[ ! -s netlist/top.mapped.$$ext ]]; then echo "Missing output: netlist/top.mapped.$$ext"; status=1; fi; \
	    done; \
	    grep 'Total cell area:' reports/area_report || true; \
	    grep -E 'Net Switching Power|Cell Leakage Power' reports/power_report || true; \
	    for f in precise_slack control_registers; do \
	      if [[ -s reports/$$f ]]; then cat reports/$$f; fi; \
	    done; \
	    grep -E 'No\. of (Violating Paths|Hold Violations)|Number of Violating Paths' reports/qor_report || true; \
	    echo 'Electrical-rule details: reports/constraint_violators and reports/violators_*'; \
	    exit "$$status"; \
	  } | tee results.txt

results:
	cat results.txt

clean:
	rm -f *.log default.svf results.txt run_config.txt defines.sv
	rm -rf reports netlist FreePDK_45nm alib-52
