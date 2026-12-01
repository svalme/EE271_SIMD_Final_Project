# Keep job identity in a procedure's local scope. The staff flow must be
# sourced at global scope for DC application variables such as link_library.
proc cs_run_job {batch_root job} {
    lassign $job job_id period area keep expected_clusters expected_pes
    cd [file join $batch_root $job_id unoptimized_verilog synth]
    set ::DESIGN_TARGET top
    set ::CLK_PERIOD $period
    set ::TARGET_AREA $area
    set ::KEEP_LOCAL_CONTROL $keep
    set ::EXPECTED_BANKS $expected_clusters
    set ::EXPECTED_PE_BANKS $expected_pes
    puts "=== BATCH BEGIN $job_id ==="
    if {[catch {uplevel #0 {source -echo -verbose dc_synth.tcl}} msg]} {
        puts "BATCH ERROR $job_id: $msg"
    }
    puts "=== BATCH END $job_id ==="
}
set batch_root $::env(CS_BATCH_DIR)
set f [open [file join $batch_root jobs.txt] r]
set batch_jobs [split [string trim [read $f]] "\n"]
close $f
foreach job $batch_jobs {cs_run_job $batch_root $job}
cd $batch_root
exit
