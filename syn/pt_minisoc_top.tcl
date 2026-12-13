proc time_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn pt_minisoc_setup.tcl]
    minisoc_pt_setup [file join $::env(MINISOC_SYNTH_DIR) minisoc_top.v] \
        $::env(MINISOC_PLL_DIV) $::env(MINISOC_RAM_OWNER)
    redirect -file clocks.rpt {report_clock}
    redirect -file check_timing.rpt {check_timing -verbose}
    redirect -file coverage.rpt {report_analysis_coverage}
    redirect -file global_setup.rpt {report_global_timing -delay_type max}
    redirect -file global_hold.rpt {report_global_timing -delay_type min}
    redirect -file setup.rpt {report_timing -delay_type max -max_paths 20}
    redirect -file hold.rpt {report_timing -delay_type min -max_paths 20}
    redirect -file violations.rpt {report_constraint -all_violators}
    # Worst path of every path group, with fanout and transitions. Extra
    # reports must never fail the timing run itself.
    if {[catch {
        redirect -file paths.rpt {
            foreach_in_collection group [get_path_groups *] {
                report_timing -group [get_object_name $group] -delay_type max -max_paths 1 \
                    -nets -transition_time -significant_digits 3
            }
        }
    } message]} { puts "PATHS_REPORT_SKIPPED: $message" }
    # Optional extra reports (diagnosis), sourced with the design loaded.
    if {[info exists ::env(MINISOC_PT_EXTRA)] && $::env(MINISOC_PT_EXTRA) ne ""} {
        if {[catch {source $::env(MINISOC_PT_EXTRA)} message]} {
            puts "EXTRA_REPORT_SKIPPED: $message"
        }
    }
}

if {[catch {time_minisoc} message]} {
    puts stderr "MINISOC_PT_FAILED: $message"
    exit 1
}
puts MINISOC_PT_DONE
exit
