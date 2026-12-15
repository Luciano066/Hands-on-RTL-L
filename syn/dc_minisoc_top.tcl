proc synthesize_minisoc {} {
    source [file join $::env(MINISOC_PROJECT_ROOT) syn minisoc_synopsys_common.tcl]
    set search [list .]
    foreach db $cell_dbs { lappend search [file dirname $db] }
    set_app_var search_path $search
    # D-CP-VT: the first compile maps to RVT only; LVT joins the target
    # library for an incremental pass that fixes the remaining violations.
    set_app_var target_library [list $cell_db]
    set_app_var link_library [concat * $cell_dbs]
    # W08: PLL mock and RAM are black boxes (integration model / macro slot).
    set_app_var hdlin_sv_interface_only_modules {minisoc_pll_mock minisoc_memory}
    # W08: time recovery/removal so DC buffers asynchronous reset nets.
    set_app_var enable_recovery_removal_arcs true
    # D-W08-SYN: buffer every net, the resets and AES key/select nets with
    # more than 1000 loads included (no high-fanout shortcut), and keep the
    # library delay cells for hold fixing in place and route.
    if {[catch {set_app_var high_fanout_net_threshold 0} message]} { puts "HIGH_FANOUT_SKIPPED: $message" }
    file mkdir work reports
    define_design_lib WORK -path work
    set_svf minisoc_top.svf
    # W09: guide_hier_map commands in the SVF, so Formality takes the RTL
    # hierarchy from the synthesis instead of inferring it (guidance only,
    # no effect on the optimization).
    if {[catch {set_app_var hdlin_enable_hier_map true} message]} { puts "HIER_MAP_SKIPPED: $message" }

    if {![analyze -format sverilog -library WORK $rtl_files]} { error {RTL analysis failed} }
    elaborate $top -library WORK
    current_design $top
    if {![link]} { error {Could not link integrated RTL} }
    if {[catch {set_verification_top} message]} { puts "VERIFICATION_TOP_SKIPPED: $message" }
    # Libraries are loaded by now (see D-W08-SYN above).
    set delay_cells [get_lib_cells -quiet */DELLN*]
    if {[sizeof_collection $delay_cells]} { set_dont_use $delay_cells }
    puts "DONT_USE delay cells: [sizeof_collection $delay_cells]"
    source [file join $project_root constraints minisoc_synopsys_clocks.tcl]

    set_units -time ns
    # D-CP-DIV: DC optimizes sys_clk for one divisor (MINISOC_DC_SYS_DIV,
    # default /1, the Week 8 target); PrimeTime signs off /1, /2, /4 and /8.
    # D-CP-R9: with the engine, core and key expansion split into small
    # hierarchies (flop to flop between them), /1 is the target again; the
    # /2 default of round 8 stays one variable away.
    set dc_div 1
    if {[info exists ::env(MINISOC_DC_SYS_DIV)] && $::env(MINISOC_DC_SYS_DIV) ne ""} {
        set dc_div $::env(MINISOC_DC_SYS_DIV)
    }
    minisoc_create_clocks $dc_div {MEM AES}
    # RAM budget of the AES owner at the same sys_clk target (D-CP-DIV); the
    # read data gets two periods (D-CP-R9). PrimeTime checks each divisor.
    minisoc_ram_budget [expr {0.5 * $dc_div}]
    # D-W08-MCP: AES round and key step get AES_*_CYCLES sys_clk cycles.
    # Keep their output pins, which anchor the exception, as real boundaries.
    minisoc_aes_multicycle
    # D-W08-IO / D-W08-CDC: interface budgets, then the asynchronous groups.
    minisoc_io_constraints
    minisoc_clock_groups
    # D-CP4: the RAM owner gates, fixed per scenario in PrimeTime.
    minisoc_gate_exceptions
    # D-CP5: keep the two library clock gates of the RAM clock as instanced.
    set icgs [get_cells -quiet {owner/mem_clock_gate/u_icg owner/aes_clock_gate/u_icg}]
    if {[sizeof_collection $icgs] != 2} { error "RAM clock gates: expected 2, found [sizeof_collection $icgs]" }
    set_dont_touch $icgs
    puts "RAM_CLOCK_ICG [lsort -unique [get_attribute $icgs ref_name]] x[sizeof_collection $icgs]"
    set_boundary_optimization [get_cells {engine/core/datapath engine/core/key_exp/key_step}] false
    set_boundary_optimization [get_cells {owner pll ram}] false
    set_dont_touch [get_cells {pll ram}]
    # D-W08-GLUE: design rules. Nets with hundreds of loads (round-key
    # select, mailbox hold enable, SPI snapshot enable) get buffer trees,
    # so PrimeTime finds no max_capacitance/max_transition violation.
    set_max_fanout 32 [current_design]
    set_max_transition 0.25 [current_design]
    # Work on every path within 0.5 ns of the worst of its group, not only
    # the worst one: counters and the other near-critical paths too.
    set_critical_range 0.5 [current_design]
    puts "DRC_LIMITS max_fanout=32 max_transition=0.25 critical_range=0.5"
    # D-W08-MARGIN: synthesis-only setup margin on clk (2 GHz). DC works
    # 50 ps past zero slack; PrimeTime signs off without this uncertainty.
    set_clock_uncertainty -setup 0.05 [get_clocks clk]
    puts "CLK_MARGIN setup=0.05 (DC only)"
    # D-CP-DIV: the same 50 ps synthesis margin on sys_clk, so the result
    # keeps some slack in PrimeTime.
    set_clock_uncertainty -setup 0.05 [get_clocks sys_clk]
    puts "SYS_TARGET div=$dc_div period=[expr {0.5 * $dc_div}] margin=0.05 (DC only)"
    # D-W08-FANOUT: keep the RTL copies of the wide-enable flops (mailbox
    # load_q, SPI freeze_q); register merging would fold them back into one.
    if {[catch {set_app_var compile_enable_register_merging false} message]} {
        puts "REG_MERGE_SKIPPED: $message"
    } else { puts "REG_MERGE disabled" }
    # D-W08-DRC (experiment): an extra design-wide max_capacitance, in
    # library units (fF), when MINISOC_DC_MAXCAP is set. PrimeTime checks the
    # upper end of the pin capacitance range, which DC does not flag.
    if {[info exists ::env(MINISOC_DC_MAXCAP)] && $::env(MINISOC_DC_MAXCAP) ne ""} {
        set_max_capacitance $::env(MINISOC_DC_MAXCAP) [current_design]
        puts "MAXCAP_LIMIT $::env(MINISOC_DC_MAXCAP)"
    }
    redirect -file reports/check_precompile.rpt {check_design}

    # Preserve the owner hierarchy so the RAM-clock pin is visible to STA.
    # D-W08-SYN: compile_ultra keeps every hierarchy (the constraints and STA
    # name hierarchical pins) and keeps register outputs uninverted.
    # MINISOC_DC_COMPILE=medium restores the earlier plain compile.
    if {[info exists ::env(MINISOC_DC_COMPILE)] && $::env(MINISOC_DC_COMPILE) eq "medium"} {
        puts "COMPILE: compile -map_effort medium -area_effort none"
        compile -map_effort medium -area_effort none
    } else {
        redirect -variable usage {help -verbose compile_ultra}
        set options {}
        foreach option {-no_autoungroup -no_seq_output_inversion} {
            if {[string first $option $usage] >= 0} { lappend options $option }
        }
        puts "COMPILE: compile_ultra $options"
        compile_ultra {*}$options
    }
    if {$lvt_db ne ""} {
        set_app_var target_library $cell_dbs
        puts "COMPILE: compile_ultra -incremental (RVT + LVT)"
        compile_ultra -incremental
    }
    change_names -rules verilog -hierarchy
    # D-CP-VT: how many leaf cells the incremental pass moved to LVT.
    set leaf [get_cells -hierarchical -quiet -filter "is_hierarchical == false"]
    set lvt_cells [filter_collection $leaf "ref_name =~ *_LVT"]
    puts "MULTI_VT lvt=[sizeof_collection $lvt_cells] leaf_cells=[sizeof_collection $leaf] lvt_library=[expr {$lvt_db ne {} ? {on} : {off}}]"
    minisoc_single [get_pins -quiet pll/sys_clk] {mapped PLL output}
    minisoc_single [get_pins -quiet owner/ram_clk_o] {mapped RAM clock output}
    redirect -file reports/check_design.rpt {check_design}
    redirect -file reports/area.rpt {report_area -hierarchy}
    redirect -file reports/timing.rpt {report_timing -delay_type max -max_paths 20}
    redirect -file reports/qor.rpt {report_qor}
    redirect -file reports/power.rpt {report_power -hierarchy}
    redirect -file reports/constraints.rpt {report_constraint -all_violators}
    redirect -file reports/drc.rpt {report_constraint -all_violators -max_capacitance -max_transition -max_fanout}
    # Wire-load model per hierarchy (compared with PrimeTime's choice).
    redirect -file reports/wire_load.rpt {
        if {[catch {report_wire_load} message]} { puts "report_wire_load: $message" }
        foreach_in_collection design [get_designs *] {
            if {[catch {get_attribute $design wire_load_model_name} model]} { set model "?" }
            puts "WLM [get_object_name $design] $model"
        }
    }
    write -format verilog -hierarchy -output minisoc_top.v
    write -format ddc -hierarchy -output minisoc_top.ddc
    write_sdc minisoc_top_synthesis.sdc
    set_svf -off
}

if {[catch {synthesize_minisoc} message]} {
    puts stderr "MINISOC_DC_FAILED: $message"
    exit 1
}
puts MINISOC_DC_DONE
exit
