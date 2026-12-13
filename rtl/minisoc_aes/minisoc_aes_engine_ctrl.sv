`timescale 1ns/1ps
`default_nettype none

// Control of the minisoc_aes_top engine: phase, word and block counters,
// status, mode flags and every enable or select of the 128-bit datapath.
// The engine keeps only the wide data flops and the core.
//
// D-CP-R2 (round 2 of the Week 8 correction plan): the library selects the
// wire-load model per hierarchy (default_wire_load_mode "enclosed"). In the
// whole engine every control net was costed with the model of the large
// block; in this small block it gets a small one. Same reason as
// D-W08-GLUE, which moved the SPI glue out of the top level.
// - The phase is one-hot: each flag is the state itself, and its next value
//   is a sum of products of flags and status inputs, with no binary phase
//   to encode or decode.
// - The reset is released by one local flop per branch of at most 12
//   flops, in this same block (D-CP2).
// - completed_next_q and last_block_q are loaded only in CORE_WAIT; their
//   inputs change only in CHECK and on the last write, at least two edges
//   before, so they get a two-cycle path (D-CP-MCP, asserted below).
// - D-CP-R3: so do the paths from their load enables (pre_q, pre_ld_q):
//   CORE_WAIT lasts at least three cycles, a late rise only skips the first
//   load, and on the fall D already equals Q.
// The D-CP1A copies (one per 32-bit slice) and the D-CP1C look-ahead are
// loaded from the same next-phase terms as the flags.
module minisoc_aes_engine_ctrl (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        cfg_valid_i,
    output logic        cfg_ready_o,
    // cfg[35:0]: NUM_BLOCKS[35:4], MODE[3:1], DECRYPT[0].
    input  logic [35:0] cfg_i,
    output logic        status_valid_o,
    input  logic        status_ready_i,
    output logic [11:0] status_o,
    output logic        mem_en_o,
    output logic        mem_wr_en_o,
    output logic [9:0]  mem_addr_o,
    input  logic        core_busy_i,
    input  logic        core_done_i,
    output logic        core_start_o,
    output logic        core_decrypt_o,
    input  logic        counter_low_ones_i,
    // Datapath enables, one copy per 32-bit slice (the counter has two);
    // result_ld_o, one per 16 bits (D-CP-R6); iv_ld_o, one per 8 bits
    // (D-CP-R8).
    output logic [3:0]  key_ld_o,
    output logic [15:0] iv_ld_o,
    output logic [3:0]  input_ld_o,
    output logic [7:0]  result_ld_o,
    output logic [3:0]  write_ld_o,
    output logic [3:0]  fb_dec_ld_o,
    output logic [3:0]  fb_enc_ld_o,
    output logic [1:0]  counter_ld_o,
    output logic [1:0]  precompute_o,
    output logic        counter_step_o,
    output logic        counter_carry_o,
    // Mode selects of the block operands, one copy per slice.
    output logic [3:0]  input_in_s_o,
    output logic [3:0]  chain_in_s_o,
    output logic [1:0]  ctr_in_s_o,
    output logic [3:0]  cbc_dec_s_o,
    output logic [3:0]  ctr_out_s_o
);
    localparam logic [2:0] MODE_ECB = 3'b000;
    localparam logic [2:0] MODE_CBC = 3'b001;
    localparam logic [2:0] MODE_CTR = 3'b101;

    // One-hot phase. CHECK validates the configuration accepted on the
    // previous edge (D-CP1A); REQUEST/CAPTURE read the four input words.
    logic in_idle_q, in_check_q, in_request_q, in_capture_q;
    logic in_start_q, in_wait_q, in_write_q, in_report_q;
    logic mem_en_q, mem_we_q, last_write_q, step_q, carry_q, pre_q;
    logic [1:0] word_q;
    logic [8:0] completed_q, num_blocks_q, completed_next_q;
    logic last_block_q;
    // Mode flags (D-W08-MODE): at most one of cbc_enc_q, cbc_dec_q and
    // ctr_q is set; all clear is ECB. core_dec_q is the core direction.
    logic cbc_enc_q, cbc_dec_q, ctr_q, core_dec_q;
    logic [3:0] key_ld_q, input_ld_q, write_ld_q;
    // D-CP-R6: the two enables still critical after round 5 drive 16 flops.
    // D-CP-R8: the IV load drives 8, in two reset branches (lo and hi).
    logic [7:0] result_ld_q, iv_ld_lo_q, iv_ld_hi_q;
    logic [3:0] fb_dec_ld_q, fb_enc_ld_q;
    logic [1:0] counter_ld_q, pre_ld_q;
    logic [3:0] input_in_s_q, chain_in_s_q, cbc_dec_s_q, ctr_out_s_q;
    logic [1:0] ctr_in_s_q;
    // Registered every cycle from cfg_i, read only in CHECK.
    logic cfg_ok_q, cfg_cbc_enc_q, cfg_cbc_dec_q, cfg_ctr_q;
    logic cfg_chain_in_q, cfg_input_in_q, cfg_core_dec_q;
    logic [8:0] cfg_blocks_q;

    // D-CP2: reset branches. Each flop drives only the reset pins of its
    // branch (and rst_state_q also cfg_ready_o).
    logic rst_state_q, rst_seq_q, rst_count_q, rst_status_q, rst_key_q, rst_ld_q;
    logic rst_wr_q, rst_fb_q, rst_mode_q, rst_sel_q, rst_out_q, rst_iv_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {rst_state_q, rst_seq_q, rst_count_q, rst_status_q, rst_key_q, rst_ld_q} <= '0;
            {rst_wr_q, rst_fb_q, rst_mode_q, rst_sel_q, rst_out_q, rst_iv_q} <= '0;
        end else begin
            {rst_state_q, rst_seq_q, rst_count_q, rst_status_q, rst_key_q, rst_ld_q} <= '1;
            {rst_wr_q, rst_fb_q, rst_mode_q, rst_sel_q, rst_out_q, rst_iv_q} <= '1;
        end
    end

    wire [31:0] requested_blocks = cfg_i[35:4];
    wire [2:0] requested_mode = cfg_i[3:1];
    wire requested_decrypt = cfg_i[0];
    wire requested_cbc = requested_mode == MODE_CBC;
    wire requested_ctr = requested_mode == MODE_CTR;
    wire valid_count = requested_blocks >= 32'd1 && requested_blocks <= 32'd256;
    wire valid_mode = requested_mode == MODE_ECB || requested_cbc || requested_ctr;

    // Next phase, one term per flag:
    // IDLE -> CHECK on cfg_valid_i; CHECK -> REQUEST (accepted) or REPORT
    // (ERROR); REQUEST -> CAPTURE; CAPTURE -> START after word 3, else
    // REQUEST; START -> WAIT when the core is free; WAIT -> WRITE on
    // core_done; WRITE -> REPORT after word 3; REPORT, once read, -> REQUEST
    // for the next block (status RUNNING) or IDLE.
    wire word_last = word_q == 2'd3;
    wire report_go = in_report_q && status_ready_i;
    wire idle_d = (in_idle_q && !cfg_valid_i) || (report_go && !status_o[0]);
    wire check_d = in_idle_q && cfg_valid_i;
    wire request_d = (in_check_q && cfg_ok_q) || (in_capture_q && !word_last) ||
                     (report_go && status_o[0]);
    wire capture_d = in_request_q;
    wire start_d = (in_capture_q && word_last) || (in_start_q && core_busy_i);
    wire wait_d = (in_start_q && !core_busy_i) || (in_wait_q && !core_done_i);
    wire write_d = (in_wait_q && core_done_i) || (in_write_q && !last_write_q);
    wire report_d = (in_check_q && !cfg_ok_q) || (in_write_q && last_write_q) ||
                    (in_report_q && !status_ready_i);

    // The branch flop keeps READY low until the engine flops leave reset.
    assign cfg_ready_o = rst_state_q && in_idle_q;
    assign status_valid_o = in_report_q;
    assign mem_en_o = mem_en_q;
    assign mem_wr_en_o = mem_we_q;
    // The largest active block index is 255. completed_q retains the ninth
    // bit for reporting 256 after the last write, when there is no new access.
    assign mem_addr_o = {completed_q[7:0], word_q};
    // The core ignores start_i while busy, and START waits for !core_busy.
    assign core_start_o = in_start_q;
    assign core_decrypt_o = core_dec_q;
    assign key_ld_o = key_ld_q;
    assign iv_ld_o = {iv_ld_hi_q, iv_ld_lo_q};
    assign input_ld_o = input_ld_q;
    assign result_ld_o = result_ld_q;
    assign write_ld_o = write_ld_q;
    assign fb_dec_ld_o = fb_dec_ld_q;
    assign fb_enc_ld_o = fb_enc_ld_q;
    assign counter_ld_o = counter_ld_q;
    assign precompute_o = pre_ld_q;
    assign counter_step_o = step_q;
    assign counter_carry_o = carry_q;
    assign input_in_s_o = input_in_s_q;
    assign chain_in_s_o = chain_in_s_q;
    assign ctr_in_s_o = ctr_in_s_q;
    assign cbc_dec_s_o = cbc_dec_s_q;
    assign ctr_out_s_o = ctr_out_s_q;

    always_ff @(posedge clk or negedge rst_state_q) begin
        if (!rst_state_q) begin
            {in_idle_q, in_check_q, in_request_q, in_capture_q} <= 4'b1000;
            {in_start_q, in_wait_q, in_write_q, in_report_q} <= 4'b0000;
        end else begin
            {in_idle_q, in_check_q, in_request_q, in_capture_q} <= {idle_d, check_d, request_d, capture_d};
            {in_start_q, in_wait_q, in_write_q, in_report_q} <= {start_d, wait_d, write_d, report_d};
        end
    end

    // RAM strobes, word index and the look-ahead of the last write.
    always_ff @(posedge clk or negedge rst_seq_q) begin
        if (!rst_seq_q) begin
            mem_en_q <= 0;
            mem_we_q <= 0;
            word_q <= 0;
            last_write_q <= 0;
            step_q <= 0;
            carry_q <= 0;
            pre_q <= 0;
        end else begin
            // D-W08-RAMIO: the strobes come straight from flops.
            mem_en_q <= request_d || write_d;
            mem_we_q <= write_d;
            if (in_check_q) word_q <= 0;
            if (in_capture_q || in_write_q) word_q <= word_q + 2'd1;
            // WRITE always runs words 0..3 on consecutive cycles (D-CP1C).
            last_write_q <= in_write_q && word_q == 2'd2;
            // D28: the low counter half steps with the write of word 3; the
            // upper half takes the carry one cycle later (REPORT).
            step_q <= in_write_q && word_q == 2'd2 && ctr_q;
            carry_q <= step_q && counter_low_ones_i;
            pre_q <= wait_d;
        end
    end

    always_ff @(posedge clk or negedge rst_count_q) begin
        if (!rst_count_q) completed_q <= 0;
        else if (in_check_q) completed_q <= 0;
        else if (last_write_q) completed_q <= completed_next_q;
    end

    always_ff @(posedge clk or negedge rst_status_q) begin
        if (!rst_status_q) status_o <= 0;
        else if (in_check_q && !cfg_ok_q) status_o <= {9'd0, 3'b100};
        else if (last_write_q) status_o <= {completed_next_q, (last_block_q ? 3'b010 : 3'b001)};
    end

    // D-CP1A: load enables per slice, from the same next-phase terms.
    always_ff @(posedge clk or negedge rst_key_q) begin
        if (!rst_key_q) begin
            key_ld_q <= '1;
            iv_ld_lo_q <= '1;
        end else begin
            key_ld_q <= {4{idle_d}};
            iv_ld_lo_q <= {8{idle_d}};
        end
    end

    always_ff @(posedge clk or negedge rst_iv_q) begin
        if (!rst_iv_q) iv_ld_hi_q <= '1;
        else iv_ld_hi_q <= {8{idle_d}};
    end

    always_ff @(posedge clk or negedge rst_ld_q) begin
        if (!rst_ld_q) begin
            input_ld_q <= '0;
            result_ld_q <= '0;
        end else begin
            input_ld_q <= {4{capture_d}};
            result_ld_q <= {8{wait_d}};
        end
    end

    always_ff @(posedge clk or negedge rst_wr_q) begin
        if (!rst_wr_q) begin
            write_ld_q <= '0;
            counter_ld_q <= '1;
            pre_ld_q <= '0;
        end else begin
            write_ld_q <= {4{write_d}};
            counter_ld_q <= {2{idle_d}};
            pre_ld_q <= {2{wait_d}};
        end
    end

    // The mode flags only change in CHECK, never next to WRITE.
    always_ff @(posedge clk or negedge rst_fb_q) begin
        if (!rst_fb_q) begin
            fb_dec_ld_q <= '0;
            fb_enc_ld_q <= '0;
        end else begin
            fb_dec_ld_q <= {4{write_d && cbc_dec_q}};
            fb_enc_ld_q <= {4{write_d && cbc_enc_q}};
        end
    end

    // Mode flags and their slice copies, loaded in CHECK when it accepts.
    wire mode_ld = in_check_q && cfg_ok_q;
    always_ff @(posedge clk or negedge rst_mode_q) begin
        if (!rst_mode_q) begin
            cbc_enc_q <= 0;
            cbc_dec_q <= 0;
            ctr_q <= 0;
            core_dec_q <= 0;
            ctr_in_s_q <= '0;
        end else if (mode_ld) begin
            cbc_enc_q <= cfg_cbc_enc_q;
            cbc_dec_q <= cfg_cbc_dec_q;
            ctr_q <= cfg_ctr_q;
            core_dec_q <= cfg_core_dec_q;
            ctr_in_s_q <= {2{cfg_ctr_q}};
        end
    end

    always_ff @(posedge clk or negedge rst_sel_q) begin
        if (!rst_sel_q) begin
            input_in_s_q <= '1;
            chain_in_s_q <= '0;
        end else if (mode_ld) begin
            input_in_s_q <= {4{cfg_input_in_q}};
            chain_in_s_q <= {4{cfg_chain_in_q}};
        end
    end

    always_ff @(posedge clk or negedge rst_out_q) begin
        if (!rst_out_q) begin
            cbc_dec_s_q <= '0;
            ctr_out_s_q <= '0;
        end else if (mode_ld) begin
            cbc_dec_s_q <= {4{cfg_cbc_dec_q}};
            ctr_out_s_q <= {4{cfg_ctr_q}};
        end
    end

    // Data flops: no reset (D-W08-RST). num_blocks_q is loaded in CHECK
    // before any CORE_WAIT reads it.
    always_ff @(posedge clk) begin
        cfg_ok_q <= valid_count && valid_mode;
        cfg_blocks_q <= requested_blocks[8:0];
        cfg_cbc_enc_q <= requested_cbc && !requested_decrypt;
        cfg_cbc_dec_q <= requested_cbc && requested_decrypt;
        cfg_ctr_q <= requested_ctr;
        cfg_chain_in_q <= (requested_cbc && !requested_decrypt) || requested_ctr;
        cfg_input_in_q <= !requested_ctr;
        cfg_core_dec_q <= requested_decrypt && !requested_ctr;
        if (mode_ld) num_blocks_q <= cfg_blocks_q;
        // D-CP-MCP: loaded only in CORE_WAIT, two cycles after any change
        // of completed_q or num_blocks_q; read on the last write.
        if (pre_q) begin
            completed_next_q <= completed_q + 9'd1;
            last_block_q <= (completed_q + 9'd1) == num_blocks_q;
        end
    end

    // synopsys translate_off
    a_phase_onehot: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot({in_idle_q, in_check_q, in_request_q, in_capture_q,
                 in_start_q, in_wait_q, in_write_q, in_report_q}))
        else $fatal(1, "ENGINE CTRL: phase is not one-hot");
    a_mode_flags: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot0({cbc_enc_q, cbc_dec_q, ctr_q}) &&
        !(core_dec_q && (ctr_q || cbc_enc_q)) && (cbc_dec_q -> core_dec_q))
        else $fatal(1, "ENGINE CTRL: inconsistent mode flags");
    a_strobes: assert property (@(posedge clk) disable iff (!rst_n)
        mem_en_q == (in_request_q || in_write_q) && mem_we_q == in_write_q)
        else $fatal(1, "ENGINE CTRL: RAM strobes differ from the phase");
    // D-CP1A: every copy equals the flag it replaces.
    a_load_copies: assert property (@(posedge clk) disable iff (!rst_n)
        key_ld_q == {4{in_idle_q}} && {iv_ld_hi_q, iv_ld_lo_q} == {16{in_idle_q}} &&
        counter_ld_q == {2{in_idle_q}} && input_ld_q == {4{in_capture_q}} &&
        result_ld_q == {8{in_wait_q}} && write_ld_q == {4{in_write_q}} &&
        fb_dec_ld_q == {4{in_write_q && cbc_dec_q}} &&
        fb_enc_ld_q == {4{in_write_q && cbc_enc_q}} &&
        pre_ld_q == {2{in_wait_q}} && pre_q == in_wait_q)
        else $fatal(1, "ENGINE CTRL: a load enable copy differs from its phase flag");
    a_mode_copies: assert property (@(posedge clk) disable iff (!rst_n)
        input_in_s_q == {4{!ctr_q}} && chain_in_s_q == {4{cbc_enc_q || ctr_q}} &&
        ctr_in_s_q == {2{ctr_q}} && cbc_dec_s_q == {4{cbc_dec_q}} &&
        ctr_out_s_q == {4{ctr_q}})
        else $fatal(1, "ENGINE CTRL: a mode select copy differs from its flag");
    // The engine's write_block_q holds the result when CORE_WAIT ends
    // because core_done only arrives inside CORE_WAIT.
    a_done_in_wait: assert property (@(posedge clk) disable iff (!rst_n)
        core_done_i |-> in_wait_q)
        else $fatal(1, "ENGINE CTRL: core_done outside CORE_WAIT");
    // D-CP1C: the look-ahead flags are current.
    a_write_lookahead: assert property (@(posedge clk) disable iff (!rst_n)
        last_write_q == (in_write_q && word_q == 2'd3) && step_q == (last_write_q && ctr_q))
        else $fatal(1, "ENGINE CTRL: last_write_q/step_q differ from the write of word 3");
    // D-CP-MCP: no input of the precomputed values changes on the edge
    // before a load, and the values are current when they are used.
    a_precompute_held: assert property (@(posedge clk) disable iff (!rst_n)
        pre_q |-> $stable({completed_q, num_blocks_q}))
        else $fatal(1, "ENGINE CTRL: completed_q/num_blocks_q changed before a precompute load");
    // D-CP-R3: the precompute enables also get two cycles. CORE_WAIT lasts
    // at least three cycles, so a late rise only skips the first load; when
    // they fall, D already equals Q (the sources are still held).
    a_wait_long: assert property (@(posedge clk) disable iff (!rst_n)
        $rose(in_wait_q) |-> ##1 in_wait_q ##1 in_wait_q)
        else $fatal(1, "ENGINE CTRL: CORE_WAIT shorter than three cycles");
    // D-CP-OP: WRITE_BACK lasts at least three cycles (it always takes four).
    a_write_long: assert property (@(posedge clk) disable iff (!rst_n)
        $rose(in_write_q) |-> ##1 in_write_q ##1 in_write_q)
        else $fatal(1, "ENGINE CTRL: WRITE_BACK shorter than three cycles");
    a_status_next: assert property (@(posedge clk) disable iff (!rst_n)
        last_write_q |-> completed_next_q == completed_q + 9'd1 &&
                         last_block_q == ((completed_q + 9'd1) == num_blocks_q))
        else $fatal(1, "ENGINE CTRL: stale precomputed completion count");
    // synopsys translate_on
endmodule

`default_nettype wire
