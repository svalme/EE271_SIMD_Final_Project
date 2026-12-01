# Timing details are optional because command options vary by tool release.
# Capture errors inside the individual report to avoid a false compile failure.
proc cs_optional_report {path command} {
    set result ""
    set failed [catch {redirect -variable result $command} message]
    set out [open $path w]
    if {$failed || [regexp {(^|\n)[ \t]*Error:} $result]} {
        puts $out "UNAVAILABLE: $command"
        puts $out $message
    }
    puts $out $result
    close $out
}

