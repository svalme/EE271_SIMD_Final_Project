# Simple synthesis script to use FreePDK/45nm libraries
file mkdir reports
file mkdir netlist
file mkdir FreePDK_45nm
remove_design -all
define_design_lib FreePDK_45nm -path "FreePDK_45nm"
set_host_options -max_cores $CORES

#####################
# Config Variables
#####################

#####################
# Path Variables
#####################
set SYN  /cad/synopsys/syn/M-2016.12-SP2/libraries/syn/
set OPENCELL_45 ./lib/

#####################
# Set Design Library
#####################
set link_library [list NangateOpenCellLibrary.db dw_foundation.sldb]
set target_library [list NangateOpenCellLibrary.db]
set synthetic_library [list  dw_foundation.sldb]
set dw_lib     $SYN
set sym_lib    $OPENCELL_45
set target_lib $OPENCELL_45
set search_path [list ./ ../rtl/  $dw_lib $target_lib $sym_lib ../params/ ]

###################
# Read Design
###################
set file_list [list \
    ./defines.sv \
    ../logical/buffer.sv \
    ../logical/controller.sv \
    ../logical/instruction_memory.sv \
    ../logical/processing_element.sv \
    ../logical/top.sv \
    ./macros/array.sv \
]
analyze -library FreePDK_45nm -format sverilog $file_list
elaborate ${DESIGN_TARGET} -architecture verilog -library FreePDK_45nm
link
set_dont_touch [get_cells u_buffer/u_output_mem]
set protected_mem [get_cells -quiet u_buffer/u_output_mem]
if {[sizeof_collection $protected_mem] != 1 ||
    ![string match array* [get_attribute $protected_mem ref_name]]} {
    error "Expected one array placeholder at u_buffer/u_output_mem"
}


##################################
# Constraints File
##################################
set CLK  "clk"
set RST  "rst_n"
create_clock $CLK -period $CLK_PERIOD
set_wire_load_model -name 1K_hvratio_1_4
set_wire_load_mode top
set_max_fanout 4.0 [get_ports "*" -filter {@port_direction != out} ]
set all_inputs_wo_rst_clk [remove_from_collection [remove_from_collection [all_inputs] [get_port $CLK]] [get_port $RST]]
set_input_delay -clock $CLK [ expr $CLK_PERIOD*3/4 ] $all_inputs_wo_rst_clk
set_driving_cell -lib_cell "INV_X1" -pin "ZN" [ get_ports "*" -filter {@port_direction == in} ]
set_input_delay -clock $CLK 0 instruction_count
set_max_area $TARGET_AREA
remove_driving_cell $RST
set_drive 0 $RST
set_dont_touch_network $RST


##########################################
# Synthesize Design (Optimize for Timing)
##########################################
set KEEP_LOCAL_CONTROL 1
set EXPECTED_BANKS [expr {($PE_COUNT + 7) / 8}]
set EXPECTED_PE_BANKS $PE_COUNT
# Narrow boundary constraints. Leave control combinational mapping and all
# datapath optimization inside/around these instances available.
proc cs_banks {prefix} {
    return [get_cells -quiet -hierarchical "*" -filter "ref_name =~ ${prefix}*"]
}
proc cs_preserve {prefix expected} {
    set cells [cs_banks $prefix]
    if {[sizeof_collection $cells] != $expected} {
        error "Expected $expected $prefix instances at elaboration"
    }
    if {$expected > 0} {
        set_ungroup $cells false
        set_boundary_optimization $cells false
    }
}
if {$KEEP_LOCAL_CONTROL} {cs_preserve cs_local_control $EXPECTED_BANKS}
if {$EXPECTED_PE_BANKS > 0} {
    cs_preserve cs_e_decode $EXPECTED_BANKS
    cs_preserve cs_e_control_bank $EXPECTED_PE_BANKS
}

# Check elaborated structure without freezing the arithmetic hierarchy.
foreach {prefix expected} [list pe_nwb_e $EXPECTED_PE_BANKS rare_unit $EXPECTED_BANKS] {
    if {[sizeof_collection [cs_banks $prefix]] != $expected} {
        error "Unexpected $prefix instance count at elaboration (expected $expected)"
    }
}
# Initial synthesis
compile_ultra

# Incremental optimization for timing closure
compile_ultra -incremental


##########################
# Generate Reports
##########################
redirect "reports/design_report" { report_design }
check_design
redirect "reports/design_check" {check_design }
report_area
redirect "reports/area_report" { report_area }
report_area -hierarchy
redirect "reports/area_report_hier" { report_area -hierarchy }
report_power
redirect "reports/power_report" { report_power -analysis_effort hi }
report_timing
report_qor
redirect "reports/qor_report" { report_qor }
check_error
redirect reports/error_checking_report {puts "check_error_return=[check_error]"}

###################################
# Save the Design DataBase
###################################
write -format verilog -hierarchy -output "netlist/top.mapped.v"

# Timing details are optional because command options vary by tool release.
# Capture errors inside the individual report to avoid a false compile failure.
proc cs_optional_report {path command} {
    set result ""
    set failed [catch {redirect -variable result $command} message]
    set out [open $path w]
    if {$failed || [regexp {(^|\n)[ \t]*[E]rror:} $result]} {
        puts $out "UNAVAILABLE: $command"
        puts $out $message
    }
    puts $out $result
    close $out
}


proc cs_register_report {prefix label expected flops {expected_width 0}} {
    set banks [cs_banks $prefix]
    set actual [sizeof_collection $banks]
    puts "$label banks: $actual / $expected"
    set populated 0
    set total 0
    set exact 0
    foreach_in_collection bank $banks {
        set bank_path [get_object_name $bank]
        set count 0
        foreach_in_collection flop $flops {
            if {[string first "$bank_path/" [get_object_name $flop]] == 0} {incr count}
        }
        puts "$bank_path : $count sequential cells"
        incr populated [expr {$count > 0}]
        incr exact [expr {$count == $expected_width}]
        incr total $count
    }
    if {$expected == 0} {
        puts "$label replication: NOT REQUESTED"
    } elseif {$actual == $expected && $populated == $expected} {
        puts "$label replication: YES"
    } else {
        puts "$label replication: NO"
    }
    puts "$label sequential cells: $total"
    if {$expected_width > 0} {
        puts "$label banks with $expected_width sequential cells: $exact / $expected"
    }
}

redirect reports/control_registers {
    set cs_flops [get_cells -hierarchical "*" -filter {is_hierarchical == false && is_sequential == true}]
    puts "Sequential cells: [sizeof_collection $cs_flops]"
    cs_register_report cs_local_control "Cluster-local control" $EXPECTED_BANKS $cs_flops
    cs_register_report cs_e_control_bank "Per-PE decoded control" $EXPECTED_PE_BANKS $cs_flops 11
    # compile_ultra can ungroup the datapath. Check mapped sequential state
    # by its original instance prefix, including underscore-separated names.
    array set cs_pe_state {}
    array set cs_shared_state {}
    foreach_in_collection flop $cs_flops {
        set path [get_object_name $flop]
        if {[regexp {^(.*pe\[[0-9]+\][./_]u_pe)[/_].*(acc_s|acc_c|vector_output)_reg(?:\[|_|$)} $path _ pe field]} {
            incr cs_pe_state($pe,$field)
        }
        if {[regexp {^(.*u_unit)[/_].*s0_acc_reg(?:\[|_|$)} $path _ unit]} {
            incr cs_shared_state($unit)
        }
    }
    set mapped_pes 0
    foreach entry [array names cs_pe_state "*,acc_s"] {
        set pe [lindex [split $entry ,] 0]
        if {[info exists cs_pe_state($pe,acc_c)] && [info exists cs_pe_state($pe,vector_output)]} {
            incr mapped_pes
        }
    }
    puts "Mapped PEs with sum, carry and output state: $mapped_pes / $EXPECTED_PE_BANKS"
    puts "Mapped shared OUT/RND units with resolve state: [array size cs_shared_state] / $EXPECTED_BANKS"
    set cs_mapped_output [get_cells -quiet u_buffer/u_output_mem]
    set cs_output_ok [expr {[sizeof_collection $cs_mapped_output] == 1 &&
        [string match array* [get_attribute $cs_mapped_output ref_name]]}]
    puts "Mapped output array placeholder: $cs_output_ok / 1"
    puts "E cluster decoders: [sizeof_collection [cs_banks cs_e_decode]] / [expr {$EXPECTED_PE_BANKS > 0 ? $EXPECTED_BANKS : 0}]"
}
# Can also be sourced against an already linked mapped design.
redirect reports/timing_report_maxsm {report_timing -delay_type max -max_paths 1 -nworst 1 -significant_digits 4}
redirect reports/timing_report_minsm {report_timing -delay_type min -max_paths 1 -nworst 1 -significant_digits 4}
# Include positive-slack near-critical paths on releases whose multi-path
# report defaults to violations only. A 1e6 ns bound excludes unconstrained
# infinite-slack paths while retaining the finite paths of interest.
redirect reports/timing_top20 {report_timing -delay_type max -max_paths 20 -nworst 1 -significant_digits 4 -slack_lesser_than 1000000}
redirect reports/timing_hold {report_timing -delay_type min -max_paths 20 -nworst 1 -significant_digits 4 -slack_lesser_than 1000000}
cs_optional_report reports/timing_top20_details {
    report_timing -delay_type max -max_paths 20 -nworst 1 -significant_digits 4 -slack_lesser_than 1000000 -nets -capacitance -transition_time
}
cs_optional_report reports/timing_hold_details {
    report_timing -delay_type min -max_paths 20 -nworst 1 -significant_digits 4 -slack_lesser_than 1000000 -nets -capacitance -transition_time
}
# -nets includes the fanout column in DC variants which support it.
cs_optional_report reports/power_hier {report_power -analysis_effort hi -hierarchy}
redirect reports/constraint_violators {report_constraint -all_violators}
foreach cs_rule {max_capacitance max_transition max_fanout} {
    cs_optional_report reports/violators_$cs_rule [list report_constraint -all_violators -$cs_rule]
}
# Classification uses the native path slack attribute, never the text in the
# presentation reports. QoR separately supplies endpoint violation counts.
cs_optional_report reports/precise_slack {
    foreach cs_delay {max min} {
        set cs_paths [get_timing_paths -delay_type $cs_delay -max_paths 1 -slack_lesser_than 1000000]
        if {[sizeof_collection $cs_paths] == 0} {
            puts "$cs_delay=NO_PATHS"
        } else {
            set cs_min Inf
            foreach_in_collection cs_path $cs_paths {
                set cs_min [expr {min($cs_min, [get_attribute $cs_path slack])}]
            }
            puts "$cs_delay=[format %.17g $cs_min]"
        }
    }
}

# Save database plus SDC so compatible DC installations can analyze without
# synthesis. The Verilog and SDC also provide a fallback for older outputs.
cs_optional_report reports/database_status {write -format ddc -hierarchy -output netlist/top.mapped.ddc}
cs_optional_report reports/sdc_status {write_sdc netlist/top.mapped.sdc}
puts "=== NWB_ABCE SYNTHESIS COMPLETE ==="
exit
