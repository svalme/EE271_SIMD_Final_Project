# check_untimed.tcl: read a finished full-design netlist and answer
#   (A) where do the timing paths into the PE accumulators start (flops, ports, memory black boxes)?
#   (B) is a path from the memory black-box outputs to the accumulators timed or unconstrained, and how long is it?
#   (C) what does check_timing say about unconstrained paths?
#   (D) how much area is buffers/inverters (broadcast-net buffering) versus everything else?
# Nothing is synthesized; the netlist is only read. Run from unoptimized_verilog/synth_full:
#   nohup nice -n 10 dc_shell-t -64bit -x "set RUN_NAME full_shared_nr_1p4; set LIB_DIR [file normalize ../synth/lib]/; source check_untimed.tcl" > check_untimed_full_shared_nr_1p4.log 2>&1 &
# Output: check_untimed_<RUN_NAME>.log (everything printed) and runs/<RUN_NAME>/reports/check_untimed_*.txt

remove_design -all
set SYN  /cad/synopsys/syn/M-2016.12-SP2/libraries/syn/
set link_library [list NangateOpenCellLibrary.db dw_foundation.sldb]
set target_library [list NangateOpenCellLibrary.db]
set synthetic_library [list dw_foundation.sldb]
set search_path [list ./ $SYN $LIB_DIR]

read_verilog -netlist runs/$RUN_NAME/netlist/top.mapped.v
# the black-box memory module normally is inside the written netlist; read the placeholder only if it is missing
if {[sizeof_collection [get_designs -quiet array*]] == 0} {
    puts "NOTE: no array design in the netlist, reading the placeholder macro"
    read_verilog -rtl ../synth/macros/array.sv
}
current_design top
link
create_clock clk -period 1.4

puts "\n===== (A) startpoints of the cones feeding the PE accumulators ====="
set acc_d [get_pins -hierarchical -filter "full_name =~ *accumulator_reg*/D"]
puts "accumulator D pins: [sizeof_collection $acc_d]"
if {[catch {
    set sp [all_fanin -to $acc_d -startpoints_only -flat]
    array unset cnt
    foreach_in_collection s $sp {
        set n [get_object_name $s]
        regsub -all {\[[0-9]+\]} $n {[N]} n2
        if {[info exists cnt($n2)]} { incr cnt($n2) } else { set cnt($n2) 1 }
    }
    foreach k [lsort [array names cnt]] { puts "STARTPOINT $k   x$cnt($k)" }
} err]} { puts "(A) failed: $err" }

puts "\n===== (B) memory black-box outputs to the accumulators ====="
set q_pins [get_pins -quiet -hierarchical -filter "full_name =~ u_buffer/*mem*/q*"]
puts "black-box q pins: [sizeof_collection $q_pins]"
if {[sizeof_collection $q_pins] > 0} {
    puts "--- constrained report (empty or 'No paths' means untimed):"
    catch {report_timing -from $q_pins -to $acc_d -max_paths 1} err1
    puts "--- including unconstrained paths (arrival time = true delay of the path):"
    catch {report_timing -unconstrained -from $q_pins -to $acc_d -max_paths 1} err2
}

puts "\n===== (reference) worst constrained path into an accumulator ====="
catch {report_timing -to $acc_d -max_paths 1}

puts "\n===== (C) check_timing ====="
catch {check_timing -verbose}

puts "\n===== (D) area by reference cell (buffers and inverters) ====="
redirect runs/$RUN_NAME/reports/check_untimed_reference.txt {report_reference}
catch {sh grep -E "BUF_|CLKBUF_|INV_|Total|Number" runs/$RUN_NAME/reports/check_untimed_reference.txt}

exit
