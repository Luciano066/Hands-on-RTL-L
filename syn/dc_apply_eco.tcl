# D-CP-ECO: applies the PrimeTime DRC changes (pt_eco_drc.tcl) to the
# synthesized design and writes the ECO netlist. The design comes from the
# DDC of the synthesis run, with its constraints, so the area, power and
# QoR reports compare directly with the synthesis ones. Formality reuses
# the synthesis SVF: the ECO adds buffers and resizes cells, without
# touching any register.
proc apply_minisoc_eco {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set synthesis $::env(MINISOC_SYNTH_DIR)
    set changes $::env(MINISOC_ECO_CHANGES)
    if {![file readable $changes]} { error "Missing ECO changes: $changes" }
    set search [list .]
    foreach db $cell_dbs { lappend search [file dirname $db] }
    set_app_var search_path $search
    set_app_var target_library $cell_dbs
    set_app_var link_library [concat * $cell_dbs]
    # Same analysis settings as the synthesis session (they are not saved in
    # the DDC): recovery/removal arcs, and no high-fanout net model. With the
    # default threshold the nets with more than 1000 loads (clocks, resets,
    # round-key select) take the high-fanout capacitance model, and the net
    # switching power read 1.1 W instead of 2.6 mW.
    set_app_var enable_recovery_removal_arcs true
    if {[catch {set_app_var high_fanout_net_threshold 0} message]} { puts "HIGH_FANOUT_SKIPPED: $message" }
    file mkdir reports
    read_ddc [file join $synthesis minisoc_top.ddc]
    current_design $top
    link
    set leaf [get_cells -hierarchical -quiet -filter "is_hierarchical == false"]
    set before [sizeof_collection $leaf]
    puts "ECO_SOURCE $synthesis"
    source $changes
    current_instance
    current_design $top
    change_names -rules verilog -hierarchy
    set leaf [get_cells -hierarchical -quiet -filter "is_hierarchical == false"]
    puts "ECO_APPLIED leaf_cells=$before->[sizeof_collection $leaf]"
    set lvt_cells [filter_collection $leaf "ref_name =~ *_LVT"]
    puts "MULTI_VT lvt=[sizeof_collection $lvt_cells] leaf_cells=[sizeof_collection $leaf] lvt_library=[expr {$lvt_db ne {} ? {on} : {off}}]"
    minisoc_single [get_pins -quiet pll/sys_clk] {ECO PLL output}
    minisoc_single [get_pins -quiet owner/ram_clk_o] {ECO RAM clock output}
    redirect -file reports/area.rpt {report_area -hierarchy}
    redirect -file reports/timing.rpt {report_timing -delay_type max -max_paths 20}
    redirect -file reports/qor.rpt {report_qor}
    redirect -file reports/power.rpt {report_power -hierarchy}
    redirect -file reports/drc.rpt {report_constraint -all_violators -max_capacitance -max_transition -max_fanout}
    write -format verilog -hierarchy -output minisoc_top.v
    write -format ddc -hierarchy -output minisoc_top.ddc
}

proc minisoc_single {collection label} {
    if {[sizeof_collection $collection] != 1} {
        error "$label: expected 1 object, found [sizeof_collection $collection]"
    }
    return $collection
}

if {[catch {apply_minisoc_eco} message]} {
    puts stderr "MINISOC_DC_ECO_FAILED: $message"
    exit 1
}
puts MINISOC_DC_ECO_DONE
exit
