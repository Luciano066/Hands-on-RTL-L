proc time_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set_app_var link_path [concat * $cell_dbs]
    read_verilog [file join $::env(MINISOC_SYNTH_DIR) minisoc_top.v]
    current_design $top
    if {![link_design $top]} { error {Could not link mapped MiniSoC} }
    source [file join $project_root constraints minisoc_synopsys_clocks.tcl]
    if {![set_units -time ns]} { error {Expected nanosecond library time units} }
    set owner $::env(MINISOC_RAM_OWNER)
    set div $::env(MINISOC_PLL_DIV)
    foreach gate {mem aes} {
        set active [expr {[string toupper $gate] eq $owner}]
        set driver [minisoc_single [get_pins -quiet owner/${gate}_gate_q_reg/Q] "$gate gate output"]
        set_case_analysis $active $driver
        # D-W08-GATE: the mapped gate flop may also feed the RAM clock gate
        # from QN, and a case value does not cross the flop: fix QN to the
        # inverse, or PT times the idle gate against the other clock.
        set inverted [get_pins -quiet owner/${gate}_gate_q_reg/QN]
        if {[sizeof_collection $inverted] && [sizeof_collection [get_nets -quiet -of_objects $inverted]]} {
            set_case_analysis [expr {!$active}] $inverted
            puts "GATE_CASE $gate Q=$active QN=[expr {!$active}]"
        } else {
            puts "GATE_CASE $gate Q=$active QN=unused"
        }
        # D-CP5: a constant does not cross the latch inside the ICG either.
        # The closed gate's output is 0, so its source clock stops there and
        # is not timed against the other clock at the RAM clock OR.
        if {!$active} {
            set_case_analysis 0 [minisoc_single [get_pins -quiet owner/${gate}_clock_gate/u_icg/GCLK] "$gate clock gate output"]
            puts "GATE_CASE $gate GCLK=0"
        }
    }
    minisoc_create_clocks $div [list $owner] 1

    set sys_period [get_attribute [get_clocks sys_clk] period]
    set ram_period [get_attribute [get_clocks ram_clk_$owner] period]
    set expected [expr {$owner eq "MEM" ? 5.0 : 0.5 * $div}]
    if {abs($sys_period - 0.5 * $div) > 0.0001 || abs($ram_period - $expected) > 0.0001} {
        error "Unexpected periods: sys_clk=$sys_period ram_clk=$ram_period"
    }
    puts "PLL_DIV=$div RAM_OWNER=$owner SYS_NS=$sys_period RAM_NS=$ram_period"
    puts {Baseline only: ideal clocks, nominal cell library, no SPEF or PLL timing; I/O delays are budgets.}
    minisoc_ram_budget $ram_period
    minisoc_aes_multicycle
    # D-W08-IO / D-W08-CDC: interface budgets; synchronization paths are
    # bounded and measured, then the asynchronous groups are declared.
    minisoc_io_constraints
    minisoc_cdc_bounds
    minisoc_clock_groups
    update_timing
    # W08: RAM is a black box. Its pins are budgeted with set_max_delay, so
    # only check that its clock pin is connected; PT does not propagate the
    # clocks attribute onto black-box pins.
    set ram_clk_pin [minisoc_single [get_pins -quiet ram/clk] {RAM clock pin}]
    set ram_net [get_nets -quiet -of_objects $ram_clk_pin]
    if {[sizeof_collection $ram_net] != 1} { error {RAM clock pin is unconnected} }
    set source_nets [get_nets -quiet -of_objects [get_pins owner/ram_clk_o]]
    set from_owner [expr {[sizeof_collection [remove_from_collection $source_nets $ram_net]] < [sizeof_collection $source_nets]}]
    set ram_clocks [get_attribute -quiet $ram_clk_pin clocks]
    set ram_clock_names [expr {[sizeof_collection $ram_clocks] ? [get_object_name $ram_clocks] : "none"}]
    puts "RAM_CLOCK_PIN net=[get_object_name $ram_net] from_owner_ram_clk_o=$from_owner clocks=$ram_clock_names (black box)"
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
