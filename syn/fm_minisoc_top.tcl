# Formality: RTL (reference) against the mapped netlist (implementation),
# with the SAED32 libraries and the SVF guidance written by DC.
# W09: every report of the match and verify steps goes to its own file. With
# MINISOC_FM_EXPECT_FAIL=1 (diagnostic exercise, see run_synopsys.sh
# equiv-diag) the run must find the intentional change: it counts all failing
# points, analyzes them and fails only if verification passes.

# A report the installed Formality does not accept is noted in the log and
# does not stop the run.
proc minisoc_fm_report {file script} {
    if {[catch {redirect -file $file $script} message]} {
        puts "FM_REPORT_SKIPPED $file: $message"
    }
}

proc minisoc_fm_expect_fail {} {
    return [expr {[info exists ::env(MINISOC_FM_EXPECT_FAIL)] && $::env(MINISOC_FM_EXPECT_FAIL) eq "1"}]
}

proc verify_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set synthesis $::env(MINISOC_SYNTH_DIR)
    set expect_fail [minisoc_fm_expect_fail]
    set_app_var synopsys_auto_setup true
    if {[info exists ::env(MINISOC_FM_TIMEOUT)]} {
        set_app_var verification_timeout_limit $::env(MINISOC_FM_TIMEOUT)
    }
    # W09: the diagnostic run lists every failing point instead of stopping
    # at the default limit.
    if {$expect_fail} {
        set_app_var verification_failing_point_limit 0
    }
    set_svf [file join $synthesis minisoc_top.svf]
    foreach db $cell_dbs { read_db -technology_library $db }

    # Compare the digital system across the same PLL and RAM boundaries used
    # by DC: both modules are read as port-only black boxes on the RTL side.
    foreach {model stub} [list \
        [file join $project_root rtl minisoc_pll minisoc_pll_mock.sv] [file join $project_root scripts w07_pll_blackbox.sv] \
        [file join $project_root rtl minisoc_mem minisoc_memory.sv] [file join $project_root scripts w08_ram_blackbox.sv]] {
        set index [lsearch -exact $rtl_files $model]
        if {$index < 0 || ![file readable $stub]} { error "Reference boundary is missing: $model" }
        set rtl_files [lreplace $rtl_files $index $index $stub]
    }
    # W09 diagnostic exercise: an altered copy of one RTL file takes the
    # place of the original in the reference.
    if {[info exists ::env(MINISOC_FM_RTL_SWAP)] && $::env(MINISOC_FM_RTL_SWAP) ne ""} {
        lassign $::env(MINISOC_FM_RTL_SWAP) original copy
        set index [lsearch -exact $rtl_files $original]
        if {$index < 0 || ![file readable $copy]} { error "Diagnostic copy does not replace a reference file: $original" }
        set rtl_files [lreplace $rtl_files $index $index $copy]
        puts "FM_DIAG_RTL $original -> $copy"
    }
    # W09 diagnostic exercise: an altered copy of the netlist.
    set netlist [file join $synthesis minisoc_top.v]
    if {[info exists ::env(MINISOC_FM_NETLIST)] && $::env(MINISOC_FM_NETLIST) ne ""} {
        set netlist $::env(MINISOC_FM_NETLIST)
        puts "FM_DIAG_NETLIST $netlist"
    }
    read_sverilog -r $rtl_files
    set_top r:/WORK/$top
    read_verilog -i $netlist
    set_top i:/WORK/$top
    # W08: RAM is a black box in synthesis; keep the same boundary here.
    set_black_box [list r:/WORK/$top/pll i:/WORK/$top/pll r:/WORK/$top/ram i:/WORK/$top/ram]
    redirect -file black_boxes.rpt {report_black_boxes}
    match
    redirect -file guidance.rpt {report_guidance -summary}
    minisoc_fm_report svf_rejeitadas.rpt {report_svf_operation -status rejected}
    redirect -file unmatched.rpt {report_unmatched_points}
    # W09: unread points (logic that reaches no compare point) are left out
    # of the report above; list them so each one can be justified.
    minisoc_fm_report unread.rpt {report_unmatched_points -status unread}
    minisoc_fm_report unread_endpoints.rpt {report_unread_endpoints}
    set passed [verify]
    redirect -file passed.rpt {report_passing_points}
    redirect -file failing.rpt {report_failing_points}
    redirect -file aborted.rpt {report_aborted_points}
    minisoc_fm_report unverified.rpt {report_unverified_points}
    if {!$passed} {
        minisoc_fm_report analise.rpt {analyze_points -failing}
    }
    if {$expect_fail} {
        if {$passed} { error {The diagnostic change was not detected: verification passed.} }
        return
    }
    if {!$passed} { error {Formality did not establish equivalence. Check the reports.} }
}

if {[catch {verify_minisoc} message]} {
    puts stderr "MINISOC_FM_FAILED: $message"
    exit 1
}
if {[minisoc_fm_expect_fail]} {
    puts MINISOC_FM_DIAG_DONE
} else {
    puts MINISOC_FM_PASS
}
exit
