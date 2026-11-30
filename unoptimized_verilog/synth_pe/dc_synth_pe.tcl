remove_design -all
define_design_lib FreePDK_45nm -path "FreePDK_45nm"
set_host_options -max_cores 16

set SYN  /cad/synopsys/syn/M-2016.12-SP2/libraries/syn/
set dw_lib     $SYN
set target_lib $LIB_DIR
set sym_lib    $LIB_DIR
set link_library [list NangateOpenCellLibrary.db dw_foundation.sldb]
set target_library [list NangateOpenCellLibrary.db]
set synthetic_library [list dw_foundation.sldb]
set search_path [list ./ $dw_lib $target_lib $sym_lib]

analyze -library FreePDK_45nm -format sverilog [list ./defines.sv ${PE_FILE}]
elaborate ${DESIGN_TARGET} -architecture verilog -library FreePDK_45nm
link

set CLK  "clk"
set RST  "rst_n"
create_clock $CLK -period $CLK_PERIOD
set_wire_load_model -name 1K_hvratio_1_4
set_wire_load_mode top
set_max_fanout 4.0 [get_ports "*" -filter {@port_direction != out}]
set_driving_cell -lib_cell "INV_X1" -pin "ZN" [get_ports "*" -filter {@port_direction == in}]
set_input_delay -clock $CLK [expr $CLK_PERIOD*0.15] [get_ports "pe_inst*"]
if {![info exists TIME_OPERANDS] || $TIME_OPERANDS != 1} {
    set_false_path -from [get_ports "vector_input*"]
    set_false_path -from [get_ports "matrix_input*"]
}
set_max_area 0
remove_driving_cell $RST
set_drive 0 $RST
set_dont_touch_network $RST

set opts "-timing_high_effort_script"
if {$RETIME == 1} {
    set_optimize_registers true -design ${DESIGN_TARGET}
    lappend opts "-retime"
}
if {$GATE_CLOCK == 1} {
    lappend opts "-gate_clock"
}
eval compile_ultra $opts
if {[info exists INCR] && $INCR == 1} {
    compile_ultra -incremental
}
if {[info exists EFFORT] && $EFFORT == "area"} {
    optimize_netlist -area
}

check_design
redirect "reports/design_check" {check_design}
redirect "reports/area_report" {report_area}
redirect "reports/area_report_hier" {report_area -hierarchy}
redirect "reports/power_report" {report_power -analysis_effort hi}
redirect "reports/timing_report_maxsm" {report_timing -significant_digits 4}
redirect "reports/qor_report" {report_qor}
redirect "reports/error_checking_report" {check_error}
write -format verilog -hierarchy -output "netlist/pe.mapped.v"

echo "time_operands=$TIME_OPERANDS effort=$EFFORT incr=$INCR period=$CLK_PERIOD retime=$RETIME gate_clock=$GATE_CLOCK file=$PE_FILE" >> results.txt
sh grep -i slack reports/timing_report_maxsm >> results.txt
sh cat reports/power_report | grep Total >> results.txt
sh cat reports/power_report | grep Cell | grep Leakage >> results.txt
sh cat reports/area_report | grep Total | grep cell >> results.txt
sh cat reports/area_report | grep "Number of sequential" >> results.txt
sh cat reports/qor_report | grep -i "Levels of Logic" >> results.txt

exit
