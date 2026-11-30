VG=ivd-gv

CLK_PERIOD=1.600
TARGET_AREA=150000
DESIGN_TARGET=top
PE_COUNT=16
RETIME=0
GATE_CLOCK=0
EFFORT=timing
INCR=0
BOTTOM_UP=0
SUB_PATTERN=pe_cluster*
PROTECT_MEM=0
SRC=../logical
TOP_FILE=
CTRL_FILE=
PE_FILE=$(SRC)/processing_element.sv
RUN_NAME=full_nr_1p6

RUN_DIR=runs/$(RUN_NAME)

SET_SYNTH_PARAMS = \
	set DESIGN_TARGET $(DESIGN_TARGET); \
	set CLK_PERIOD $(CLK_PERIOD); \
	set TARGET_AREA $(TARGET_AREA); \
	set LIB_DIR $(abspath ../synth/lib)/; \
	set LOGICAL_DIR $(abspath $(SRC)); \
	set PE_FILE $(abspath $(PE_FILE)); \
	set ARRAY_MACRO $(abspath ../synth/macros/array.sv); \
	set PE_COUNT $(PE_COUNT); \
	set RETIME $(RETIME); \
	set GATE_CLOCK $(GATE_CLOCK); \
	set EFFORT $(EFFORT); \
	set INCR $(INCR); \
	set BOTTOM_UP $(BOTTOM_UP); \
	set SUB_PATTERN $(SUB_PATTERN); \
	set PROTECT_MEM $(PROTECT_MEM);

DC_COMMAND_STRING = "$(SET_SYNTH_PARAMS) source -echo -verbose $(abspath dc_synth_full.tcl)"

synthesize:
	mkdir -p $(RUN_DIR)/reports $(RUN_DIR)/netlist
	cd $(RUN_DIR) && $(VG) --pe_count $(PE_COUNT) --out defines.sv
	cd $(RUN_DIR) && dc_shell-t -64bit -x $(DC_COMMAND_STRING) 2>&1 | tee -i compile.log

launch:
	@test "$(origin RUN_NAME)" = "command line" || { echo "give a unique name: make launch RUN_NAME=<name> ..."; exit 1; }
	@test ! -d $(RUN_DIR) || { echo "$(RUN_DIR) already exists; pick a new RUN_NAME"; exit 1; }
	@# snapshot of the sources: a run reads its own copy, so queued runs are not affected by later changes to ../logical
	@mkdir -p $(RUN_DIR)/src && cp $(SRC)/*.sv $(RUN_DIR)/src/
	@if [ -n "$(TOP_FILE)" ]; then cp $(TOP_FILE) $(RUN_DIR)/src/top.sv; fi
	@if [ -n "$(CTRL_FILE)" ]; then cp $(CTRL_FILE) $(RUN_DIR)/src/controller.sv; fi
	@bash record_manifest.sh $(RUN_DIR) "TOP_FILE=$(TOP_FILE) CTRL_FILE=$(CTRL_FILE) RUN_NAME=$(RUN_NAME) CLK_PERIOD=$(CLK_PERIOD) PE_COUNT=$(PE_COUNT) RETIME=$(RETIME) PROTECT_MEM=$(PROTECT_MEM) BOTTOM_UP=$(BOTTOM_UP) EFFORT=$(EFFORT) INCR=$(INCR) GATE_CLOCK=$(GATE_CLOCK) PE_FILE=$(PE_FILE)" > /dev/null
	@nohup nice -n 10 $(MAKE) synthesize RUN_NAME=$(RUN_NAME) SRC=$(RUN_DIR)/src > /dev/null 2>&1 &
	@echo "started $(RUN_NAME)  log: $(RUN_DIR)/compile.log  summary: $(RUN_DIR)/results.txt"

clean:
	rm -rf runs
