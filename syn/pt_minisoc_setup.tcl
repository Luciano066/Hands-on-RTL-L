# Shared PrimeTime setup of one scenario: mapped netlist, PLL divisor and
# RAM owner (case analysis on the owner gates), clocks and every timing
# exception. Used by the timing run (pt_minisoc_top.tcl) and by the DRC
# ECO (pt_eco_drc.tcl), so both see the same constraints.
proc minisoc_pt_setup {netlist div owner} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set_app_var link_path [concat * $cell_dbs]
    read_verilog $netlist
    current_design $top
    if {![link_design $top]} { error {Could not link mapped MiniSoC} }
    source [file join $project_root constraints minisoc_synopsys_clocks.tcl]
    if {![set_units -time ns]} { error {Expected nanosecond library time units} }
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
}
