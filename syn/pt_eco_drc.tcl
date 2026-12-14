# D-CP-ECO: design-rule ECO in PrimeTime (item 3 of the Week 8 correction
# plan). DC closes its own DRC, but PrimeTime checks the upper end of the
# pin capacitance range and still flags max_capacitance/max_transition on
# hundreds of nets; a DC-side limit made it worse (D-W08-DRC). Here PT fixes
# what it flags itself, by cell sizing and buffer insertion, without
# breaking the timing of the loaded scenario (/1 with the AES owner by
# default, the tightest sys_clk, since round 10 (D-CP-R10); it was /2
# while /1 did not close). The changes go to DC (dc_apply_eco.tcl),
# which writes the ECO netlist for PrimeTime and Formality.
# D-CP-R11: after the design rules, a setup ECO toward the DC margin. The
# same 50 ps setup uncertainty that DC uses (D-W08-MARGIN) is put on clk
# and sys_clk, so every path under +50 ps becomes a violator, and
# fix_eco_timing resizes cells on them (stronger drive or LVT), keeping
# hold. A second design-rule pass, still under the margin, cleans up what
# the resizing loaded; then the uncertainty goes away, so ECO_AFTER reads
# like sign-off. MINISOC_ECO_SETUP_MARGIN=0 skips the setup ECO.
proc minisoc_drc_counts {} {
    redirect -variable cap {report_constraint -all_violators -max_capacitance}
    redirect -variable tran {report_constraint -all_violators -max_transition}
    return [list [regexp -all {VIOLATED} $cap] [regexp -all {VIOLATED} $tran]]
}

proc minisoc_eco_margin {} {
    if {[info exists ::env(MINISOC_ECO_SETUP_MARGIN)] && $::env(MINISOC_ECO_SETUP_MARGIN) ne ""} {
        set margin $::env(MINISOC_ECO_SETUP_MARGIN)
    } else { set margin 0.05 }
    if {![string is double -strict $margin] || $margin < 0} { error "ECO: bad setup margin $margin" }
    return $margin
}

proc minisoc_worst {group} {
    set path [get_timing_paths -group $group -delay_type max -max_paths 1]
    if {![sizeof_collection $path]} { return none }
    return [format %.3f [get_attribute $path slack]]
}

proc eco_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn pt_minisoc_setup.tcl]
    set div $::env(MINISOC_PLL_DIV)
    set owner $::env(MINISOC_RAM_OWNER)
    minisoc_pt_setup [file join $::env(MINISOC_SYNTH_DIR) minisoc_top.v] $div $owner
    # The PLL and RAM boundaries and the library clock gates of the RAM clock
    # stay as synthesized (they are dont_touch in DC as well).
    set fixed [get_cells -quiet {pll ram owner/mem_clock_gate/u_icg owner/aes_clock_gate/u_icg}]
    if {[sizeof_collection $fixed] != 4} { error "ECO: expected 4 fixed cells, found [sizeof_collection $fixed]" }
    set_dont_touch $fixed
    # Buffers: the RVT non-inverting buffers (low leakage); sizing may still
    # pick any equivalent cell of the linked libraries.
    set buffers {}
    foreach name [get_object_name [get_lib_cells -quiet */NBUFFX*_RVT]] { lappend buffers [file tail $name] }
    set buffers [lsort -unique $buffers]
    if {![llength $buffers]} { error {ECO: no NBUFFX*_RVT buffer in the libraries} }
    puts "ECO_SCENARIO div=$div owner=$owner buffers=[join $buffers ,]"

    lassign [minisoc_drc_counts] cap tran
    # The reset group too: fix_eco_drc may buffer reset trees (D-CP-R9).
    puts "ECO_BEFORE cap=$cap tran=$tran sys_clk=[minisoc_worst sys_clk] clk=[minisoc_worst clk] reset=[minisoc_worst {**async_default**}]"
    redirect -file drc_before.rpt {report_constraint -all_violators -max_capacitance -max_transition}
    fix_eco_drc -type max_capacitance -methods {size_cell insert_buffer} -buffer_list $buffers
    fix_eco_drc -type max_transition -methods {size_cell insert_buffer} -buffer_list $buffers
    update_timing
    set margin [minisoc_eco_margin]
    if {$margin > 0} {
        set clocks [get_clocks {clk sys_clk}]
        if {[sizeof_collection $clocks] != 2} { error "ECO: expected clocks clk and sys_clk" }
        set_clock_uncertainty -setup $margin $clocks
        update_timing
        puts "ECO_TIMING_BEFORE margin=$margin sys_clk=[minisoc_worst sys_clk] clk=[minisoc_worst clk] reset=[minisoc_worst {**async_default**}]"
        fix_eco_timing -type setup -methods {size_cell}
        fix_eco_drc -type max_capacitance -methods {size_cell insert_buffer} -buffer_list $buffers
        fix_eco_drc -type max_transition -methods {size_cell insert_buffer} -buffer_list $buffers
        update_timing
        puts "ECO_TIMING_AFTER margin=$margin sys_clk=[minisoc_worst sys_clk] clk=[minisoc_worst clk] reset=[minisoc_worst {**async_default**}]"
        set_clock_uncertainty -setup 0 $clocks
        update_timing
    }
    lassign [minisoc_drc_counts] cap tran
    puts "ECO_AFTER cap=$cap tran=$tran sys_clk=[minisoc_worst sys_clk] clk=[minisoc_worst clk] reset=[minisoc_worst {**async_default**}]"
    redirect -file drc_after.rpt {report_constraint -all_violators -max_capacitance -max_transition}
    write_changes -format dctcl -output eco_changes.tcl
    write_changes -format ptsh -output eco_changes_pt.tcl
    if {![file exists eco_changes.tcl]} { error {ECO: no change file was written} }
    set f [open eco_changes.tcl]
    set lines [llength [split [string trim [read $f]] \n]]
    close $f
    puts "ECO_CHANGES lines=$lines"
}

if {[catch {eco_minisoc} message]} {
    puts stderr "MINISOC_PT_ECO_FAILED: $message"
    exit 1
}
puts MINISOC_PT_ECO_DONE
exit
