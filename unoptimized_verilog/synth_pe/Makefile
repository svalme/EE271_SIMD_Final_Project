VG=ivd-gv

CLK_PERIOD=2.000
PE_FILE=../logical/processing_element.sv
DESIGN_TARGET=processing_element
RETIME=1
GATE_CLOCK=0
EFFORT=timing
INCR=0
TIME_OPERANDS=0
RUN_NAME=baseline

RUN_DIR=runs/$(RUN_NAME)

SET_SYNTH_PARAMS = \
	set DESIGN_TARGET $(DESIGN_TARGET); \
	set CLK_PERIOD $(CLK_PERIOD); \
	set PE_FILE $(abspath $(PE_FILE)); \
	set LIB_DIR $(abspath ../synth/lib)/; \
	set RETIME $(RETIME); \
	set GATE_CLOCK $(GATE_CLOCK); \
	set EFFORT $(EFFORT); \
	set INCR $(INCR); \
	set TIME_OPERANDS $(TIME_OPERANDS);

DC_COMMAND_STRING = "$(SET_SYNTH_PARAMS) source -echo -verbose $(abspath dc_synth_pe.tcl)"

synthesize:
	mkdir -p $(RUN_DIR)/reports $(RUN_DIR)/netlist
	cd $(RUN_DIR) && $(VG) --out defines.sv
	cd $(RUN_DIR) && dc_shell-t -64bit -x $(DC_COMMAND_STRING) 2>&1 | tee -i compile.log

launch:
	@test "$(origin RUN_NAME)" = "command line" || { echo "give a unique name: make launch RUN_NAME=<name> ..."; exit 1; }
	@test ! -d $(RUN_DIR) || { echo "$(RUN_DIR) already exists; pick a new RUN_NAME"; exit 1; }
	@nohup nice -n 10 $(MAKE) synthesize RUN_NAME=$(RUN_NAME) > /dev/null 2>&1 &
	@echo "started $(RUN_NAME)  log: $(RUN_DIR)/compile.log  summary: $(RUN_DIR)/results.txt"

clean:
	rm -rf runs
