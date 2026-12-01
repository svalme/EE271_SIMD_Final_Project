# Standalone PE synthesis, based on the course DC script.
# Invoked in an isolated run directory by the Makefile.
file mkdir reports
file mkdir netlist
file mkdir FreePDK_45nm
remove_design -all
define_design_lib FreePDK_45nm -path FreePDK_45nm
set_host_options -max_cores $::env(PE_CORES)

set SYN /cad/synopsys/syn/M-2016.12-SP2/libraries/syn/
set OPENCELL_45 $::env(PE_LIB_DIR)
set search_path [list . $SYN $OPENCELL_45]
set link_library [list * NangateOpenCellLibrary.db dw_foundation.sldb]
set target_library [list NangateOpenCellLibrary.db]
set synthetic_library [list dw_foundation.sldb]

analyze -library FreePDK_45nm -format sverilog [list ./defines.sv ./processing_element.sv]
elaborate processing_element -architecture verilog -library FreePDK_45nm
current_design processing_element
link

# Screen all functional input paths, including mode/opcode and operands.
# This is a controlled standalone constraint, not the full top-level budget.
set CLK_PERIOD $::env(PE_CLK_PERIOD)
set CLK [get_ports clk]
set RST [get_ports rst_n]
create_clock -name clk -period $CLK_PERIOD $CLK
set_wire_load_model -name 1K_hvratio_1_4
set_wire_load_mode top
set_max_fanout 4.0 [all_inputs]
set data_inputs [remove_from_collection [remove_from_collection [all_inputs] $CLK] $RST]
set_input_delay -clock clk $::env(PE_INPUT_DELAY) $data_inputs
set_output_delay -clock clk $::env(PE_OUTPUT_DELAY) [all_outputs]
set_driving_cell -lib_cell INV_X1 -pin ZN $data_inputs
set_drive 0 $RST
set_dont_touch_network $RST
set_max_area 0

# Same optimization policy for baseline and reuse: no retiming or gating.
compile_ultra

redirect reports/design_check {check_design}
redirect reports/area_report {report_area}
redirect reports/power_report {report_power -analysis_effort hi}
redirect reports/timing_report_maxsm {report_timing -significant_digits 4}
redirect reports/timing_top10 {report_timing -significant_digits 4 -max_paths 10}
redirect reports/timing_inputs {report_timing -from $data_inputs -significant_digits 4 -max_paths 10}
set inst_ports [get_ports -quiet pe_inst*]
if {[sizeof_collection $inst_ports] > 0} {
    redirect reports/timing_instruction {report_timing -from $inst_ports -significant_digits 4 -max_paths 10}
}
redirect reports/timing_reg_to_reg {report_timing -from [all_registers] -to [all_registers] -significant_digits 4 -max_paths 10}
redirect reports/qor_report {report_qor}
redirect reports/error_checking_report {check_error}
write -format verilog -hierarchy -output netlist/pe.mapped.v
exit
