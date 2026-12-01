# Can also be sourced against an already linked mapped design.
redirect reports/timing_report_maxsm {report_timing -delay_type max -max_paths 1 -nworst 1 -significant_digits 4}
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
