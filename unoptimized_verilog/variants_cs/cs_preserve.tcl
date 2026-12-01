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
