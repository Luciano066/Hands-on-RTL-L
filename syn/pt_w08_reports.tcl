# W08 extra PrimeTime reports, sourced through MINISOC_PT_EXTRA with the
# design loaded (see syn/pt_minisoc_top.tcl). Same file as the final W08
# run: worst slack per path group (wns.rpt), worst path per endpoint
# family (familias.rpt), worst I/O paths in the log and the complete
# constraint set of the scenario (pt_minisoc_top.sdc).
# W08 diagnosis: worst slack of every path group, then the worst path into
# each endpoint family.
if {[catch {
redirect -file wns.rpt {
    foreach_in_collection group [get_path_groups *] {
        set name [get_object_name $group]
        foreach type {max min} {
            set path [get_timing_paths -group $name -delay_type $type -max_paths 1]
            if {[sizeof_collection $path]} {
                puts "WNS $type $name [get_attribute $path slack]"
            }
        }
    }
}
} message]} { puts "WNS_REPORT_SKIPPED: $message" }
if {[catch {
redirect -file familias.rpt {
    foreach {name patterns} {
        ctrl {ctrl/*_reg*/D}
        owner {owner/*_q_reg*/D}
        spi_controle {spi/cfg_valid_o_reg/D spi/status_q_reg*/D spi/command_reject_o_reg/D spi/count_ok_q_reg/D spi/*_control_q_reg*/D spi/act_*_reg*/D spi/status_valid_q_reg/D spi/read_wait_q_reg/D spi/response_pending_q_reg/D}
        spi_dados {spi/cfg_o_reg*/D spi/words_q_reg*/D spi/response_q_reg*/D spi/read_*_q_reg*/D spi/status_in_q_reg*/D}
        mailbox {cdc/config_box/*_reg*/D cdc/status_box/*_reg*/D}
        engine_dados {engine/write_block_q_reg*/D engine/chaining_q_reg*/D engine/input_block_q_reg*/D engine/key_q_reg*/D engine/counter_q_reg*/D engine/counter_*_next_q_reg*/D engine/counter_low_ones_q_reg/D engine/completed_next_q_reg*/D engine/last_block_q_reg/D}
        engine_controle {engine/phase_q_reg*/D engine/word_q_reg*/D engine/completed_q_reg*/D engine/status_o_reg*/D engine/in_*_q_reg/D engine/ctr_carry_q_reg/D engine/mem_*_q_reg/D engine/num_blocks_q_reg*/D engine/mode_q_reg*/D engine/cfg_*_q_reg*/D engine/*_ld_q_reg*/D engine/*_s_q_reg*/D engine/last_write_q_reg/D engine/step_q_reg/D engine/rst_*_q_reg/D engine/cbc_*_q_reg/D engine/ctr_q_reg/D engine/chain_in_q_reg/D engine/input_in_q_reg/D engine/core_dec_q_reg/D}
        core {engine/core/state_q_reg*/D engine/core/data_o_reg*/D engine/core/*_q_reg*/D engine/core/key_exp/*_reg*/D}
        ram_entrada {ram/en_i ram/wr_en_i ram/addr_i* ram/data_i*}
    } {
        set pins [get_pins -quiet $patterns]
        puts "### FAMILIA $name pinos=[sizeof_collection $pins]"
        if {[sizeof_collection $pins]} {
            report_timing -to $pins -delay_type max -max_paths 1 -nets -transition_time -significant_digits 3
        }
    }
    set pins [get_pins -quiet ram/data_o*]
    puts "### FAMILIA ram_saida pinos=[sizeof_collection $pins]"
    if {[sizeof_collection $pins]} {
        report_timing -from $pins -delay_type max -max_paths 1 -nets -transition_time -significant_digits 3
    }
}
} message]} { puts "FAMILY_REPORT_SKIPPED: $message" }
# W08 final: worst input and output paths (setup and hold).
if {[catch {
    foreach type {max min} {
        set data_ins [remove_from_collection [all_inputs] [get_ports {clk spi_sclk mem_clk}]]
        set path [get_timing_paths -from $data_ins -delay_type $type -max_paths 1]
        if {[sizeof_collection $path]} {
            puts "IO entradas $type folga=[get_attribute $path slack] de=[get_object_name [get_attribute $path startpoint]] para=[get_object_name [get_attribute $path endpoint]]"
        }
        set path [get_timing_paths -to [all_outputs] -delay_type $type -max_paths 1]
        if {[sizeof_collection $path]} {
            puts "IO saidas $type folga=[get_attribute $path slack] de=[get_object_name [get_attribute $path startpoint]] para=[get_object_name [get_attribute $path endpoint]]"
        }
    }
} message]} { puts "IO_REPORT_SKIPPED: $message" }
# Complete constraint set of this scenario (clocks, groups, I/O, exceptions).
if {[catch {write_sdc pt_minisoc_top.sdc} message]} { puts "SDC_WRITE_SKIPPED: $message" }
