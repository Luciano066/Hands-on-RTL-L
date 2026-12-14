# W08 extra PrimeTime reports, sourced through MINISOC_PT_EXTRA with the
# design loaded (see syn/pt_minisoc_top.tcl). Same file as the final W08
# run: worst slack per path group (wns.rpt), worst path per endpoint
# family (familias.rpt), the worst recovery and removal endpoints
# (recuperacao.rpt), worst I/O paths in the log and the complete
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
        spi_dados {spi/cfg_o_reg*/D spi/g_word*/word_q_reg*/D spi/response/word_q_reg*/D spi/read_*_q_reg*/D spi/status_in_q_reg*/D}
        mailbox {cdc/config_box/*_reg*/D cdc/status_box/*_reg*/D}
        engine_dados {engine/blk*/*_reg*/D engine/ctr/*_reg*/D}
        engine_controle {engine/ctrl/*_reg*/D}
        core {engine/core/st*/*_reg*/D engine/core/ctrl/*_reg*/D}
        key_exp {engine/core/key_exp/kctrl/*_reg*/D engine/core/key_exp/ks*/*_reg*/D}
        ram_entrada {ram/en_i ram/wr_en_i ram/addr_i* ram/data_i*}
        reg_chaining {engine/blk*/chain_q_reg*/D}
        reg_write_block {engine/blk*/write_q_reg*/D}
        reg_input {engine/blk*/input_q_reg*/D}
        reg_state {engine/core/st*/state_q_reg*/D engine/core/st*/hold_q_reg*/D}
        reg_key_bank {engine/core/key_exp/ks*/bank*_reg*/D}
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
# D-CP-R12: worst asynchronous (recovery/removal) endpoints, one line each,
# so a reset net that is close to the limit shows up without a new run.
# The catch sits inside the redirect, so a failure is written to the report
# itself. PT returns only violating paths when -max_paths is above 1, so the
# slack filter is opened explicitly to list the passing endpoints too.
if {[catch {
redirect -file recuperacao.rpt {
    if {[catch {
        set groups [get_path_groups -quiet {**async_default**}]
        puts "### grupos_assincronos=[sizeof_collection $groups]"
        foreach_in_collection group $groups {
            set name [get_object_name $group]
            foreach {type count} {max 20 min 5} {
                set paths [get_timing_paths -group $name -delay_type $type \
                    -max_paths $count -slack_lesser_than 100.0]
                puts "### $name $type caminhos=[sizeof_collection $paths]"
                foreach_in_collection path $paths {
                    puts "REC $type [get_attribute $path slack]\
                        [get_object_name [get_attribute $path startpoint]] ->\
                        [get_object_name [get_attribute $path endpoint]]"
                }
            }
        }
    } message]} { puts "RECOVERY_REPORT_SKIPPED: $message" }
}
} message]} { puts "RECOVERY_REDIRECT_SKIPPED: $message" }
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
