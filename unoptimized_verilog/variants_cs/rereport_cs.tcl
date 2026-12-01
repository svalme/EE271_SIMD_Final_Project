# Run inside a fresh output directory. Inputs are absolute paths. This script
# links an existing map only, so it does not modify the original artifacts.
set search_path [list . $::env(CS_LIBRARY_DIR)]
set target_library [list NangateOpenCellLibrary.db]
set link_library [concat "*" $target_library]
set src $::env(CS_MAPPED_DESIGN)
if {[string equal -nocase [file extension $src] ".ddc"]} {
    read_ddc $src
    current_design top
    link
} else {
    read_verilog $src
    current_design top
    link
    read_sdc $::env(CS_MAPPED_SDC)
}
file mkdir reports
# The timing reporter's optional command capture is shared with the batch.
source [file join $::env(CS_VARIANT_DIR) cs_report_helpers.tcl]
source [file join $::env(CS_VARIANT_DIR) cs_timing_reports.tcl]
redirect reports/qor_report {report_qor}
exit
