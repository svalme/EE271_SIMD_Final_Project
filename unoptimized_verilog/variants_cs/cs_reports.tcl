source cs_report_helpers.tcl

proc cs_register_report {prefix label expected flops} {
    set banks [cs_banks $prefix]
    set actual [sizeof_collection $banks]
    puts "$label banks: $actual / $expected"
    set populated 0
    set total 0
    foreach_in_collection bank $banks {
        set bank_path [get_object_name $bank]
        set count 0
        foreach_in_collection flop $flops {
            if {[string first "$bank_path/" [get_object_name $flop]] == 0} {incr count}
        }
        puts "$bank_path : $count sequential cells"
        incr populated [expr {$count > 0}]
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
}

redirect reports/control_registers {
    set cs_flops [get_cells -hierarchical "*" -filter {is_hierarchical == false && is_sequential == true}]
    puts "Sequential cells: [sizeof_collection $cs_flops]"
    cs_register_report cs_local_control "Cluster-local control" $EXPECTED_BANKS $cs_flops
    cs_register_report cs_e_control_bank "Per-PE decoded control" $EXPECTED_PE_BANKS $cs_flops
    puts "E cluster decoders: [sizeof_collection [cs_banks cs_e_decode]] / [expr {$EXPECTED_PE_BANKS > 0 ? $EXPECTED_BANKS : 0}]"
}
source cs_timing_reports.tcl

# Save database plus SDC so compatible DC installations can analyze without
# synthesis. The Verilog and SDC also provide a fallback for older outputs.
cs_optional_report reports/database_status {write -format ddc -hierarchy -output netlist/top.mapped.ddc}
cs_optional_report reports/sdc_status {write_sdc netlist/top.mapped.sdc}
