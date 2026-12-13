# Shared DC/PT clock model. The PLL boundary is abstract and clocks are ideal.
proc minisoc_single {collection description} {
    if {[sizeof_collection $collection] != 1} { error "Expected one $description" }
    return $collection
}

# W08: minisoc_memory is a black box standing in for a single-port SRAM macro.
# Budget its pins like a synchronous macro clocked by ram_clk: inputs settle
# MINISOC_RAM_TSU before the edge, data_o is valid MINISOC_RAM_TCQ after it.
# Placeholder values until the instructor's macro (.lib) is adopted.
proc minisoc_ram_budget {period} {
    set tsu [expr {[info exists ::env(MINISOC_RAM_TSU)] ? $::env(MINISOC_RAM_TSU) : 0.10}]
    set tcq [expr {[info exists ::env(MINISOC_RAM_TCQ)] ? $::env(MINISOC_RAM_TCQ) : 0.20}]
    set ins [get_pins -quiet {ram/en_i ram/wr_en_i ram/addr_i* ram/data_i*}]
    set outs [get_pins -quiet ram/data_o*]
    if {[sizeof_collection $ins] != 44 || [sizeof_collection $outs] != 32} {
        error "RAM black-box pins not found: [sizeof_collection $ins] inputs, [sizeof_collection $outs] outputs"
    }
    set_max_delay [expr {$period - $tsu}] -to $ins
    set_max_delay [expr {$period - $tcq}] -from $outs
    # The external memory host reaches the RAM only through the owner mux
    # while mem_clk clocks it: its port paths always get the mem_clk budget
    # (more specific than the -to/-from budgets above).
    set mem_period [get_attribute [get_clocks mem_clk] period]
    set mem_ins [get_ports {mem_i_data* mem_i_wr_en mem_i_addr*}]
    set_max_delay [expr {$mem_period - $tsu}] -from $mem_ins -to $ins
    set_max_delay [expr {$mem_period - $tcq}] -from $outs -to [get_ports mem_o_data*]
    puts "RAM_BUDGET period=$period tsu=$tsu tcq=$tcq mem_port_period=$mem_period"
}

# D-W08-IO: interface timing. Without board or host data, the external
# device takes MINISOC_IO_BUDGET (default 40%) of each interface period;
# minimum delays are 0 (hold). SPI mode 0: the host changes MOSI on SCLK
# falling edges and samples MISO on rising edges; CS only changes while
# SCLK idles low, at least a quarter period after the last falling edge
# (provisional host contract, like the CS-high time), so its minimum delay
# is T/4. The memory host launches and samples on mem_clk rising edges.
# Values in library units (ns, fF); driving cell and load are placeholders.
proc minisoc_io_constraints {} {
    set budget [expr {[info exists ::env(MINISOC_IO_BUDGET)] ? $::env(MINISOC_IO_BUDGET) : 0.4}]
    set spi [expr {$budget * [get_attribute [get_clocks spi_sclk] period]}]
    set mem [expr {$budget * [get_attribute [get_clocks mem_clk] period]}]
    set spi_in [get_ports {spi_cs_n spi_mosi}]
    set cs_min [expr {0.25 * [get_attribute [get_clocks spi_sclk] period]}]
    set mem_in [get_ports {mem_i_data* mem_i_wr_en mem_i_addr*}]
    set mem_out [get_ports mem_o_data*]
    set_input_delay -clock spi_sclk -clock_fall -max $spi $spi_in
    set_input_delay -clock spi_sclk -clock_fall -min 0 [get_ports spi_mosi]
    set_input_delay -clock spi_sclk -clock_fall -min $cs_min [get_ports spi_cs_n]
    set_output_delay -clock spi_sclk -max $spi [get_ports spi_miso]
    set_output_delay -clock spi_sclk -min 0 [get_ports spi_miso]
    set_input_delay -clock mem_clk -max $mem $mem_in
    set_input_delay -clock mem_clk -min 0 $mem_in
    set_output_delay -clock mem_clk -max $mem $mem_out
    set_output_delay -clock mem_clk -min 0 $mem_out
    # rst_n asserts asynchronously; each domain releases it through its own
    # synchronizer, and those outputs are timed (recovery/removal).
    set_false_path -from [get_ports rst_n]
    # MISO is 0 while CS is high and miso_q stays in reset until the first
    # SCLK falling edge of the frame: the CS -> MISO gate carries no data.
    set_false_path -from [get_ports spi_cs_n] -to [get_ports spi_miso]
    # A failing command prints Error: even inside catch, and the runners
    # reject any log with Error: lines, so check before calling.
    set data_ins [remove_from_collection [all_inputs] [get_ports {clk spi_sclk mem_clk}]]
    if {[sizeof_collection [get_lib_cells -quiet */NBUFFX2_RVT]] == 1} {
        set_driving_cell -lib_cell NBUFFX2_RVT $data_ins
    } else {
        puts "IO_DRIVE_SKIPPED: NBUFFX2_RVT not found once in the loaded libraries"
    }
    set_load 4 [all_outputs]
    puts "IO_BUDGET fraction=$budget spi_ns=$spi cs_min_ns=$cs_min mem_ns=$mem drive=NBUFFX2_RVT load_fF=4"
}

# D-W08-CDC: asynchronous clock groups. sys_clk comes from clk through the
# PLL, so they form one synchronous group with the AES RAM clock; spi_sclk
# and mem_clk (with the host RAM clock) are independent of it.
proc minisoc_clock_groups {} {
    set groups {}
    set names {}
    foreach group {{clk sys_clk ram_clk_AES} {spi_sclk} {mem_clk ram_clk_MEM}} {
        set clocks [get_clocks -quiet $group]
        if {[sizeof_collection $clocks]} {
            # Clock names, not collection handles: a handle kept in a Tcl
            # list is not reference-counted and may be freed.
            set clock_names [get_object_name $clocks]
            lappend groups -group $clock_names
            lappend names "\{$clock_names\}"
        }
    }
    set_clock_groups -asynchronous -name minisoc_async {*}$groups
    puts "CLOCK_GROUPS asynchronous [join $names { }]"
}

# D-W08-CDC (PrimeTime): synchronization paths. Every crossing between the
# asynchronous groups (two-flop synchronizer inputs and the bundled data of
# the SPI frame mailbox and response) is bounded to one destination period,
# data path only (clock edges and latency ignored), and measured before the
# clock groups are declared, so the log keeps its slack whatever priority
# the tool then gives the groups. The CS synchronizer starts at a port with
# an SCLK-relative input delay; the CS-high contract (>= 12 clk cycles)
# covers it, so it is excluded.
proc minisoc_cdc_bounds {} {
    # -datapath_only where the tool has it; with ideal clocks
    # -ignore_clock_latency, or no option, gives the same data-path bound.
    # Read the usage instead of trying: a rejected option prints Error:.
    set usage ""
    catch {redirect -variable usage {help -verbose set_max_delay}}
    set option {}
    foreach candidate {-datapath_only -ignore_clock_latency} {
        if {[string first $candidate $usage] >= 0} { set option [list $candidate]; break }
    }
    set label [expr {[llength $option] ? [lindex $option 0] : "sem opcao"}]
    set_false_path -from [get_ports spi_cs_n] -to [get_clocks -quiet {clk sys_clk}]
    foreach {from to} {spi_sclk clk spi_sclk sys_clk clk spi_sclk sys_clk spi_sclk
                       mem_clk clk mem_clk sys_clk clk mem_clk sys_clk mem_clk} {
        set src [get_clocks -quiet $from]
        set dst [get_clocks -quiet $to]
        if {![sizeof_collection $src] || ![sizeof_collection $dst]} continue
        set bound [get_attribute $dst period]
        set_max_delay $bound {*}$option -from $src -to $dst
        set path [get_timing_paths -from $src -to $dst -delay_type max -max_paths 1]
        if {[sizeof_collection $path]} {
            puts "CDC $from->$to limite=$bound ($label) folga=[get_attribute $path slack] de=[get_object_name [get_attribute $path startpoint]] para=[get_object_name [get_attribute $path endpoint]]"
        } else {
            puts "CDC $from->$to sem caminhos"
        }
    }
}

# D-CP4 (Design Compiler only): each RAM owner gate changes only during an
# ownership handoff, while its side is quiet: the host has stopped external
# transactions (D26) before mem_gate_q changes, and the engine is idle,
# with no RAM read, whenever aes_gate_q changes. PrimeTime fixes each gate
# per scenario by case analysis (D-W08-GATE), which removes these arcs; DC
# keeps both owners at once and would time the negative-edge gate against
# the data outputs it qualifies. The same paths become false paths here.
proc minisoc_gate_exceptions {} {
    set mem_gate [minisoc_single [get_cells -quiet owner/mem_gate_q_reg] {mem gate flop}]
    set aes_gate [minisoc_single [get_cells -quiet owner/aes_gate_q_reg] {AES gate flop}]
    set mem_out [get_ports mem_o_data*]
    set aes_out [get_pins -quiet owner/aes_data_o*]
    if {[sizeof_collection $mem_out] != 32 || [sizeof_collection $aes_out] != 32} {
        error "Gate exception targets: [sizeof_collection $mem_out] mem_o_data, [sizeof_collection $aes_out] aes_data_o"
    }
    set_false_path -from $mem_gate -to $mem_out
    set_false_path -from $aes_gate -through $aes_out
    puts "GATE_EXCEPTIONS mem_gate_q->mem_o_data aes_gate_q->aes_data_o (DC only)"
}

# D-W08-MCP: cycles per AES round evaluation and per key-schedule step, read
# from the RTL package so the constraint and the RTL cannot disagree.
proc minisoc_aes_cycles {} {
    set package [file join $::env(MINISOC_PROJECT_ROOT) rtl minisoc_aes aes_transforms_pkg.sv]
    set channel [open $package r]
    set text [read $channel]
    close $channel
    set cycles {}
    foreach name {AES_ROUND_CYCLES AES_KEY_CYCLES} {
        if {![regexp [format {localparam int %s = ([0-9]+);} $name] $text -> value] || $value < 1} {
            error "Cannot read $name from $package"
        }
        lappend cycles $value
    }
    return $cycles
}

# Enable-based multicycle paths. The FSM holds every input of the round
# datapath (and of the key step) for N cycles and captures the output only on
# the last one; simulation assertions check this. Only paths through the
# datapath output pins are relaxed: counters, phases and enables stay
# single-cycle. Hold keeps its original edge (N-1).
proc minisoc_aes_multicycle {} {
    foreach {round_cycles key_cycles} [minisoc_aes_cycles] break
    foreach {name pattern cycles} [list \
        round engine/core/datapath/state_o* $round_cycles \
        key engine/core/key_exp/key_step/next_key_o* $key_cycles] {
        set pins [get_pins -quiet $pattern]
        if {[sizeof_collection $pins] != 128} {
            error "AES $name multicycle pins: expected 128, found [sizeof_collection $pins]"
        }
        if {$cycles > 1} {
            set_multicycle_path $cycles -setup -through $pins
            set_multicycle_path [expr {$cycles - 1}] -hold -through $pins
        }
    }
    puts "AES_MULTICYCLE round=$round_cycles key=$key_cycles"
    # D-CP-MCP: the engine's precomputed counter step and completion values
    # load only in CORE_WAIT, at least two edges after their sources last
    # changed (RTL assertions a_counter_held and a_precompute_held).
    # D-CP-R3: their load enables get two cycles too: CORE_WAIT lasts three
    # cycles or more (a_wait_long), a late rise only skips the first load and
    # on the fall D already equals Q.
    foreach {name sources n_sources targets n_targets} {
        counter {engine/counter_q_reg* engine/ctrl/pre_ld_q_reg*} 66
            {engine/counter_low_next_q_reg* engine/counter_high_next_q_reg* engine/counter_low_ones_q_reg} 65
        completion {engine/ctrl/completed_q_reg* engine/ctrl/num_blocks_q_reg* engine/ctrl/pre_q_reg} 19
            {engine/ctrl/completed_next_q_reg* engine/ctrl/last_block_q_reg} 10
    } {
        set from [get_cells -quiet $sources]
        set to [get_cells -quiet $targets]
        if {[sizeof_collection $from] != $n_sources || [sizeof_collection $to] != $n_targets} {
            error "Precompute $name multicycle: expected $n_sources/$n_targets flops, found [sizeof_collection $from]/[sizeof_collection $to]"
        }
        set_multicycle_path 2 -setup -from $from -to $to
        set_multicycle_path 1 -hold -from $from -to $to
    }
    puts "PRECOMPUTE_MULTICYCLE counter=2 completion=2 enables=2"
    # D-CP-OP: operands that stop well before the one load that matters.
    # - state: the core keeps the block of its acceptance edge; the mode
    #   selects, chaining_q and counter_q stop at least 9 edges before it
    #   (input_block_q, loaded on the edge before, stays single-cycle).
    # - result: write_block_q keeps the load of the core_done cycle; the
    #   selects, chaining_q and input_block_q stop long before (core_data_o
    #   stays single-cycle).
    # - feedback: chaining_q loads in all four WRITE_BACK cycles from
    #   input_block_q or core data_o, which stopped at least two edges before
    #   the first one; a late enable rise skips a load and its fall reloads
    #   the same value.
    # RTL assertions a_state_operands_held, a_result_operands_held,
    # a_feedback_held and a_write_long check each case.
    foreach {name sources n_sources targets n_targets} {
        state {engine/ctrl/input_in_s_q_reg* engine/ctrl/chain_in_s_q_reg* engine/ctrl/ctr_in_s_q_reg*
               engine/chaining_q_reg* engine/counter_q_reg*} 202
            {engine/core/state_q_reg*} 128
        result {engine/ctrl/cbc_dec_s_q_reg* engine/ctrl/ctr_out_s_q_reg*
                engine/chaining_q_reg* engine/input_block_q_reg*} 264
            {engine/write_block_q_reg*} 128
        feedback {engine/ctrl/fb_dec_ld_q_reg* engine/ctrl/fb_enc_ld_q_reg*
                  engine/input_block_q_reg* engine/core/data_o_reg*} 264
            {engine/chaining_q_reg*} 128
    } {
        set from [get_cells -quiet $sources]
        set to [get_cells -quiet $targets]
        if {[sizeof_collection $from] != $n_sources || [sizeof_collection $to] != $n_targets} {
            error "Operand $name multicycle: expected $n_sources/$n_targets flops, found [sizeof_collection $from]/[sizeof_collection $to]"
        }
        set_multicycle_path 2 -setup -from $from -to $to
        set_multicycle_path 1 -hold -from $from -to $to
    }
    puts "OPERAND_MULTICYCLE state=2 result=2 feedback=2"
}

proc minisoc_create_clocks {pll_div ram_owners {pll_boundary_waveform 0}} {
    if {$pll_div ni {1 2 4 8}} { error "Unsupported PLL divisor: $pll_div" }
    foreach {name period} {clk 0.500 spi_sclk 40.000 mem_clk 5.000} {
        create_clock -name $name -period $period \
            [minisoc_single [get_ports -quiet $name] "port $name"]
    }
    set ref [get_ports clk]
    set pll [minisoc_single [get_pins -quiet pll/sys_clk] {PLL output}]
    set ram [minisoc_single [get_pins -quiet owner/ram_clk_o] {RAM clock output}]
    if {$pll_boundary_waveform} {
        # PrimeTime has no path through the abstract PLL. Use its nominal
        # output waveform at the boundary without inventing an internal arc.
        set period [expr {0.5 * $pll_div}]
        set rise [expr {$pll_div == 1 ? 0.0 : 0.25}]
        create_clock -name sys_clk -period $period \
            -waveform [list $rise [expr {$rise + $period / 2.0}]] $pll
    } elseif {$pll_div == 1} {
        create_generated_clock -name sys_clk -source $ref -master_clock clk -add -divide_by 1 $pll
    } else {
        set edges [list 2 [expr {2 + $pll_div}] [expr {2 + 2 * $pll_div}]]
        create_generated_clock -name sys_clk -source $ref -master_clock clk -add -edges $edges $pll
    }
    foreach owner $ram_owners {
        switch -- $owner {
            MEM { set master mem_clk; set source [get_ports mem_clk] }
            AES { set master sys_clk; set source $pll }
            default { error "Unknown RAM owner: $owner" }
        }
        create_generated_clock -name ram_clk_$owner -source $source -master_clock $master -add -divide_by 1 $ram
    }
}
