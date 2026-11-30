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

set file_list [list \
    ./defines.sv \
    ${LOGICAL_DIR}/buffer.sv \
    ${LOGICAL_DIR}/controller.sv \
    ${LOGICAL_DIR}/instruction_memory.sv \
    ${PE_FILE} \
    ${LOGICAL_DIR}/top.sv \
    ${ARRAY_MACRO} \
]
analyze -library FreePDK_45nm -format sverilog $file_list
elaborate ${DESIGN_TARGET} -architecture verilog -library FreePDK_45nm
link

# ---- bottom-up: compile the sub-designs (clusters or PEs) alone first, freeze them, then compile the top ----
if {[info exists BOTTOM_UP] && $BOTTOM_UP == 1} {
    set sub_names [list]
    foreach_in_collection dd [get_designs -quiet $SUB_PATTERN] { lappend sub_names [get_object_name $dd] }
    puts "BOTTOM_UP: compiling sub-designs first: $sub_names"
    foreach d $sub_names {
        current_design $d
        create_clock clk -period $CLK_PERIOD
        set_wire_load_model -name 1K_hvratio_1_4
        set_wire_load_mode top
        # control inputs come from registers in the controller / sequencer; operands come from the untimed memories
        set_input_delay -clock clk [expr $CLK_PERIOD*0.15] [get_ports -quiet {pe_inst* ser_* pe_inst_valid* pe_mode_oh* pe_op_oh* cs_mode*}]
        set_false_path -from [get_ports -quiet {vector_input* matrix_input*}]
        set_output_delay -clock clk [expr $CLK_PERIOD*0.1] [all_outputs]
        set_driving_cell -lib_cell "INV_X1" -pin "ZN" [get_ports "*" -filter {@port_direction == in}]
        remove_driving_cell rst_n
        set_drive 0 rst_n
        set_dont_touch_network rst_n
        set_max_area 0
        compile_ultra -timing_high_effort_script
        redirect "reports/sub_${d}_area" { report_area }
        redirect "reports/sub_${d}_timing" { report_timing -significant_digits 4 }
        redirect "reports/sub_${d}_power" { report_power -analysis_effort hi }
        set_dont_touch $d
    }
    current_design ${DESIGN_TARGET}
}

set CLK  "clk"
set RST  "rst_n"
create_clock $CLK -period $CLK_PERIOD
set_wire_load_model -name 1K_hvratio_1_4
set_wire_load_mode top
set_max_fanout 4.0 [get_ports "*" -filter {@port_direction != out}]
set all_inputs_wo_rst_clk [remove_from_collection [remove_from_collection [all_inputs] [get_port $CLK]] [get_port $RST]]
set_input_delay -clock $CLK [ expr $CLK_PERIOD*3/4 ] $all_inputs_wo_rst_clk
set_driving_cell -lib_cell "INV_X1" -pin "ZN" [ get_ports "*" -filter {@port_direction == in} ]
set_input_delay -clock $CLK 0 instruction_count
set_max_area $TARGET_AREA
remove_driving_cell $RST
set_drive 0 $RST
set_dont_touch_network $RST

if {[info exists PROTECT_MEM] && $PROTECT_MEM == 1} {
    set_dont_touch [get_cells -hierarchical -filter "ref_name =~ array*"]
}
if {[info exists PROTECT_MEM] && $PROTECT_MEM == 2} {
    set_dont_touch [get_cells u_buffer/u_output_mem]
}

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

redirect "reports/design_report" { report_design }
check_design
redirect "reports/design_check" {check_design}
report_area
redirect "reports/area_report" { report_area }
redirect "reports/area_report_hier" { report_area -hierarchy }
report_power
redirect "reports/power_report" { report_power -analysis_effort hi }
report_timing
redirect "reports/timing_report_maxsm" { report_timing -significant_digits 4 }
report_qor
redirect "reports/qor_report" { report_qor }
check_error
redirect "reports/error_checking_report" { check_error }
write -format verilog -hierarchy -output "netlist/top.mapped.v"

echo "bottom_up=$BOTTOM_UP sub=$SUB_PATTERN effort=$EFFORT incr=$INCR period=$CLK_PERIOD retime=$RETIME gate_clock=$GATE_CLOCK protect_mem=$PROTECT_MEM pe_count=$PE_COUNT pe_file=$PE_FILE" >> results.txt
sh cat reports/error_checking_report >> results.txt
sh grep -i slack reports/timing_report_maxsm >> results.txt
sh cat reports/power_report | grep Total >> results.txt
sh cat reports/power_report | grep Cell | grep Leakage >> results.txt
sh cat reports/area_report | grep Total | grep cell >> results.txt
sh cat reports/area_report | grep "Number of sequential" >> results.txt
sh cat reports/area_report | grep "Number of cells" >> results.txt
sh cat reports/qor_report | grep -i "Levels of Logic" >> results.txt

exit
