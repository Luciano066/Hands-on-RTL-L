proc verify_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set synthesis $::env(MINISOC_SYNTH_DIR)
    set_app_var synopsys_auto_setup true
    if {[info exists ::env(MINISOC_FM_TIMEOUT)]} {
        set_app_var verification_timeout_limit $::env(MINISOC_FM_TIMEOUT)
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
    read_sverilog -r $rtl_files
    set_top r:/WORK/$top
    read_verilog -i [file join $synthesis minisoc_top.v]
    set_top i:/WORK/$top
    # W08: RAM is a black box in synthesis; keep the same boundary here.
    set_black_box [list r:/WORK/$top/pll i:/WORK/$top/pll r:/WORK/$top/ram i:/WORK/$top/ram]
    redirect -file black_boxes.rpt {report_black_boxes}
    match
    redirect -file guidance.rpt {report_guidance -summary}
    redirect -file unmatched.rpt {report_unmatched_points}
    set passed [verify]
    redirect -file passed.rpt {report_passing_points}
    redirect -file failing.rpt {report_failing_points}
    redirect -file aborted.rpt {report_aborted_points}
    if {!$passed} { error {Formality did not establish equivalence. Check the reports.} }
}

if {[catch {verify_minisoc} message]} {
    puts stderr "MINISOC_FM_FAILED: $message"
    exit 1
}
puts MINISOC_FM_PASS
exit
