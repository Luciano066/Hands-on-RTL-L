`timescale 1ns/1ps
`default_nettype none

// Control of the minisoc_aes_top engine: phase, word and block counters,
// status, mode flags and the control copies of the block slices and the
// counter. The engine itself only connects small hierarchies.
//
// D-CP-R2 (round 2 of the Week 8 correction plan): the library selects the
// wire-load model per hierarchy (default_wire_load_mode "enclosed"), so the
// control lives in this small block. The phase is one-hot and each reset
// branch has at most 12 flops (D-CP2). completed_next_q and last_block_q
// are loaded only in CORE_WAIT and get a two-cycle path (D-CP-MCP).
//
// D-CP-R9 (round 9): every signal that leaves or enters this block crosses
// the engine (a large hierarchy), so it starts at a flop of the sender and
// ends at one flop of the receiver, at most through one gate:
// - cfg_valid_i is registered (v_q); READY rises four edges later, for one
//   cycle, from its own flop (rdy_box_q). The producer holds valid and data
//   until READY (standard valid/ready). The slices, the counter and the cfg_*
//   flops load the configuration on that acceptance edge, at least four
//   edges after the data settled (two-cycle path in the constraints).
// - The slices and the counter get one flop per control and per slice, and
//   register it once more (one cycle of look-ahead).
// - The core gets START from core_start_q and returns DONE into done_e_q.
//   RESULT and LOAD follow CORE_WAIT: write_block loads at the end of LOAD.
// - status_ready_i reaches only the REPORT flag and its output copy; the
//   cycle after REPORT (ACK) is decoded from rep_d1_q.
//
// D-CP-R12: rst_n holds three copies of the engine reset (minisoc_aes_top,
// rst_fan), each driving three reset branches, so no reset net from the
// engine drives more than four flops here.
module minisoc_aes_engine_ctrl (
    input  logic        clk,
    input  logic [2:0]  rst_n,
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
    // One copy per 32-bit block slice.
    output logic [3:0]  load_cfg_o,
    output logic [3:0]  capture_o,
    output logic [3:0]  result_o,
    output logic [3:0]  write_o,
    output logic [3:0]  fb_dec_o,
    output logic [3:0]  fb_enc_o,
    output logic [3:0]  mode_enc_o,
    output logic [3:0]  mode_dec_o,
    output logic [3:0]  mode_ctr_o,
    // Counter: one copy per 32-bit half.
    output logic [1:0]  ctr_load_o,
    output logic [1:0]  ctr_wait_o,
    output logic        ctr_step_o
);
    localparam logic [2:0] MODE_ECB = 3'b000;
    localparam logic [2:0] MODE_CBC = 3'b001;
    localparam logic [2:0] MODE_CTR = 3'b101;

    // One-hot phase (with the decoded ACK cycle). CHECK validates the
    // configuration accepted on the previous edge; REQUEST/CAPTURE read the
    // four input words; RESULT and LOAD bring the core result into the
    // slices; REPORT holds the status until it is read.
    logic in_idle_q, in_check_q, in_request_q, in_capture_q, in_start_q;
    logic in_wait_q, in_result_q, in_load_q, in_write_q, in_report_q, rep_d1_q;
    // Configuration handshake.
    logic v_q, ldc_q, ldc2_q, rdy_q, rdy_box_q;
    logic core_start_q, done_e_q, sv_box_q;
    logic mem_en_q, mem_we_q, last_write_q, step_pre_q, pre_q;
    logic [1:0] word_q, ctr_ld_q, ctr_wait_q;
    logic [8:0] completed_q, num_blocks_q, completed_next_q;
    logic last_block_q;
    // Mode flags (D-W08-MODE): at most one of cbc_enc_q, cbc_dec_q and
    // ctr_q is set; all clear is ECB. core_dec_q is the core direction.
    logic cbc_enc_q, cbc_dec_q, ctr_q, core_dec_q;
    logic [3:0] ld_s_q, cap_s_q, res_s_q, wrp_s_q, fbd_s_q, fbe_s_q;
    logic [3:0] enc_s_q, dec_s_q, ctr_s_q;
    // Loaded on the acceptance edge, read only in CHECK. Only these flops
    // are named cfg_* (pattern of the configuration multicycle).
    logic cfg_ok_q, cfg_cbc_enc_q, cfg_cbc_dec_q, cfg_ctr_q, cfg_dec_q;
    logic [8:0] cfg_blocks_q;

    // D-CP2: reset branches. Each flop drives only the reset pins of its
    // branch; D-CP-R12: three branches per reset copy.
    logic rst_state_q, rst_hs_q, rst_seq_q, rst_ld_q, rst_wr_q;
    logic rst_mode_q, rst_msel_q, rst_count_q, rst_status_q;
    always_ff @(posedge clk or negedge rst_n[0]) begin
        if (!rst_n[0]) {rst_state_q, rst_hs_q, rst_seq_q} <= '0;
        else {rst_state_q, rst_hs_q, rst_seq_q} <= '1;
    end
    always_ff @(posedge clk or negedge rst_n[1]) begin
        if (!rst_n[1]) {rst_ld_q, rst_wr_q, rst_mode_q} <= '0;
        else {rst_ld_q, rst_wr_q, rst_mode_q} <= '1;
    end
    always_ff @(posedge clk or negedge rst_n[2]) begin
        if (!rst_n[2]) {rst_msel_q, rst_count_q, rst_status_q} <= '0;
        else {rst_msel_q, rst_count_q, rst_status_q} <= '1;
    end

    wire [31:0] requested_blocks = cfg_i[35:4];
    wire [2:0] requested_mode = cfg_i[3:1];
    wire requested_decrypt = cfg_i[0];
    wire requested_cbc = requested_mode == MODE_CBC;
    wire requested_ctr = requested_mode == MODE_CTR;
    wire valid_count = requested_blocks >= 32'd1 && requested_blocks <= 32'd256;
    wire valid_mode = requested_mode == MODE_ECB || requested_cbc || requested_ctr;

    // Next phase, one term per flag:
    // IDLE -> CHECK on the acceptance edge; CHECK -> REQUEST (accepted) or
    // REPORT (ERROR); REQUEST -> CAPTURE; CAPTURE -> START after word 3, else
    // REQUEST; START -> WAIT (one cycle: the core is always idle here);
    // WAIT -> RESULT on core_done; RESULT -> LOAD -> WRITE; WRITE -> REPORT
    // after word 3; REPORT, once read, -> ACK -> REQUEST for the next block
    // (status RUNNING) or IDLE.
    wire ack = rep_d1_q && !in_report_q;
    wire word_last = word_q == 2'd3;
    wire idle_d = (in_idle_q && !rdy_q) || (ack && !status_o[0]);
    wire check_d = in_idle_q && rdy_q;
    wire request_d = (in_check_q && cfg_ok_q) || (in_capture_q && !word_last) ||
                     (ack && status_o[0]);
    wire capture_d = in_request_q;
    wire start_d = in_capture_q && word_last;
    wire wait_d = in_start_q || (in_wait_q && !done_e_q);
    wire result_d = in_wait_q && done_e_q;
    wire load_d = in_result_q;
    wire write_d = in_load_q || (in_write_q && !last_write_q);
    wire report_d = (in_check_q && !cfg_ok_q) || (in_write_q && last_write_q) ||
                    (in_report_q && !status_ready_i);
    // WRITE on the next cycle but one (see a_copies).
    wire wr_pre_d = in_result_q || in_load_q || (in_write_q && !word_q[1]);
    wire ldc_d = in_idle_q && v_q && !ldc_q && !ldc2_q && !rdy_q;

    assign cfg_ready_o = rdy_box_q;
    assign status_valid_o = sv_box_q;
    assign mem_en_o = mem_en_q;
    assign mem_wr_en_o = mem_we_q;
    // The largest active block index is 255. completed_q retains the ninth
    // bit for reporting 256 after the last write, when there is no new access.
    assign mem_addr_o = {completed_q[7:0], word_q};
    assign core_start_o = core_start_q;
    assign core_decrypt_o = core_dec_q;
    assign load_cfg_o = ld_s_q;
    assign capture_o = cap_s_q;
    assign result_o = res_s_q;
    assign write_o = wrp_s_q;
    assign fb_dec_o = fbd_s_q;
    assign fb_enc_o = fbe_s_q;
    assign mode_enc_o = enc_s_q;
    assign mode_dec_o = dec_s_q;
    assign mode_ctr_o = ctr_s_q;
    assign ctr_load_o = ctr_ld_q;
    assign ctr_wait_o = ctr_wait_q;
    assign ctr_step_o = step_pre_q;

    always_ff @(posedge clk or negedge rst_state_q) begin
        if (!rst_state_q) begin
            {in_idle_q, in_check_q, in_request_q, in_capture_q, in_start_q} <= 5'b10000;
            {in_wait_q, in_result_q, in_load_q, in_write_q, in_report_q} <= 5'b00000;
            rep_d1_q <= 0;
        end else begin
            {in_idle_q, in_check_q, in_request_q, in_capture_q, in_start_q} <=
                {idle_d, check_d, request_d, capture_d, start_d};
            {in_wait_q, in_result_q, in_load_q, in_write_q, in_report_q} <=
                {wait_d, result_d, load_d, write_d, report_d};
            rep_d1_q <= in_report_q;
        end
    end

    // Handshakes. v_q is the only load of cfg_valid_i; READY and the status
    // VALID come from their own flops.
    always_ff @(posedge clk or negedge rst_hs_q) begin
        if (!rst_hs_q) begin
            {v_q, ldc_q, ldc2_q, rdy_q, rdy_box_q} <= '0;
            {core_start_q, done_e_q, sv_box_q} <= '0;
        end else begin
            v_q <= cfg_valid_i;
            ldc_q <= ldc_d;
            ldc2_q <= ldc_q;
            rdy_q <= ldc2_q;
            rdy_box_q <= ldc2_q;
            core_start_q <= start_d;
            done_e_q <= core_done_i;
            sv_box_q <= report_d;
        end
    end

    // RAM strobes, word index and the look-ahead flags.
    always_ff @(posedge clk or negedge rst_seq_q) begin
        if (!rst_seq_q) begin
            mem_en_q <= 0;
            mem_we_q <= 0;
            word_q <= 0;
            last_write_q <= 0;
            step_pre_q <= 0;
            pre_q <= 0;
            ctr_ld_q <= '0;
            ctr_wait_q <= '0;
        end else begin
            // D-W08-RAMIO: the strobes come straight from flops.
            mem_en_q <= request_d || write_d;
            mem_we_q <= write_d;
            if (in_check_q) word_q <= 0;
            if (in_capture_q || in_write_q) word_q <= word_q + 2'd1;
            // WRITE always runs words 0..3 on consecutive cycles (D-CP1C).
            last_write_q <= in_write_q && word_q == 2'd2;
            // D28: the low counter half steps with the write of word 3 and
            // the upper half takes the carry one cycle later (REPORT). The
            // counter registers this flag once more.
            step_pre_q <= in_write_q && word_q == 2'd1 && ctr_q;
            pre_q <= wait_d;
            ctr_ld_q <= {2{ldc_q}};
            ctr_wait_q <= {2{wait_d}};
        end
    end

    // Slice copies: configuration load, RAM word capture and the result.
    always_ff @(posedge clk or negedge rst_ld_q) begin
        if (!rst_ld_q) begin
            ld_s_q <= '0;
            cap_s_q <= '0;
            res_s_q <= '0;
        end else begin
            ld_s_q <= {4{ldc_q}};
            cap_s_q <= {4{capture_d}};
            res_s_q <= {4{result_d}};
        end
    end

    // Slice copies of WRITE and of the CBC feedback (mode flags only change
    // in CHECK, never next to WRITE).
    always_ff @(posedge clk or negedge rst_wr_q) begin
        if (!rst_wr_q) begin
            wrp_s_q <= '0;
            fbd_s_q <= '0;
            fbe_s_q <= '0;
        end else begin
            wrp_s_q <= {4{wr_pre_d}};
            fbd_s_q <= {4{wr_pre_d && cbc_dec_q}};
            fbe_s_q <= {4{wr_pre_d && cbc_enc_q}};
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
            ctr_s_q <= '0;
        end else if (mode_ld) begin
            cbc_enc_q <= cfg_cbc_enc_q;
            cbc_dec_q <= cfg_cbc_dec_q;
            ctr_q <= cfg_ctr_q;
            core_dec_q <= cfg_dec_q;
            ctr_s_q <= {4{cfg_ctr_q}};
        end
    end

    always_ff @(posedge clk or negedge rst_msel_q) begin
        if (!rst_msel_q) begin
            enc_s_q <= '0;
            dec_s_q <= '0;
        end else if (mode_ld) begin
            enc_s_q <= {4{cfg_cbc_enc_q}};
            dec_s_q <= {4{cfg_cbc_dec_q}};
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

    // Data flops: no reset (D-W08-RST). The cfg_* flops load on the
    // acceptance edge, num_blocks_q in CHECK before any CORE_WAIT reads it.
    always_ff @(posedge clk) begin
        if (rdy_q) begin
            cfg_ok_q <= valid_count && valid_mode;
            cfg_blocks_q <= requested_blocks[8:0];
            cfg_cbc_enc_q <= requested_cbc && !requested_decrypt;
            cfg_cbc_dec_q <= requested_cbc && requested_decrypt;
            cfg_ctr_q <= requested_ctr;
            cfg_dec_q <= requested_decrypt && !requested_ctr;
        end
        if (mode_ld) num_blocks_q <= cfg_blocks_q;
        // D-CP-MCP: loaded only in CORE_WAIT, two cycles after any change
        // of completed_q or num_blocks_q; read on the last write.
        if (pre_q) begin
            completed_next_q <= completed_q + 9'd1;
            last_block_q <= (completed_q + 9'd1) == num_blocks_q;
        end
    end

    // synopsys translate_off
    a_phase_onehot: assert property (@(posedge clk) disable iff (!(&rst_n))
        $onehot({in_idle_q, in_check_q, in_request_q, in_capture_q, in_start_q,
                 in_wait_q, in_result_q, in_load_q, in_write_q, in_report_q, ack}))
        else $fatal(1, "ENGINE CTRL: phase is not one-hot");
    a_mode_flags: assert property (@(posedge clk) disable iff (!(&rst_n))
        $onehot0({cbc_enc_q, cbc_dec_q, ctr_q}) &&
        !(core_dec_q && (ctr_q || cbc_enc_q)) && (cbc_dec_q -> core_dec_q))
        else $fatal(1, "ENGINE CTRL: inconsistent mode flags");
    a_mode_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        enc_s_q == {4{cbc_enc_q}} && dec_s_q == {4{cbc_dec_q}} && ctr_s_q == {4{ctr_q}})
        else $fatal(1, "ENGINE CTRL: a mode copy differs from its flag");
    a_strobes: assert property (@(posedge clk) disable iff (!(&rst_n))
        mem_en_q == (in_request_q || in_write_q) && mem_we_q == in_write_q)
        else $fatal(1, "ENGINE CTRL: RAM strobes differ from the phase");
    // D-CP-R9: READY once, in IDLE, with VALID held and the data unchanged
    // on the edge before the acceptance (two-cycle path of the cfg_* flops).
    a_cfg_accept: assert property (@(posedge clk) disable iff (!(&rst_n))
        rdy_q |-> in_idle_q && cfg_valid_i && $stable(cfg_i))
        else $fatal(1, "ENGINE CTRL: configuration accepted without held VALID/data");
    a_cfg_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        rdy_box_q == rdy_q && ld_s_q == {4{ldc2_q}} && ctr_ld_q == {2{ldc2_q}})
        else $fatal(1, "ENGINE CTRL: a READY/load copy differs from the handshake");
    // D-CP-R9: every copy equals the flag it replaces.
    a_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        cap_s_q == {4{in_capture_q}} && res_s_q == {4{in_result_q}} &&
        wrp_s_q == {4{in_load_q || (in_write_q && !last_write_q)}} &&
        fbd_s_q == (wrp_s_q & {4{cbc_dec_q}}) && fbe_s_q == (wrp_s_q & {4{cbc_enc_q}}) &&
        core_start_q == in_start_q && sv_box_q == in_report_q &&
        pre_q == in_wait_q && ctr_wait_q == {2{in_wait_q}})
        else $fatal(1, "ENGINE CTRL: a control copy differs from its phase flag");
    // The core is idle at START (it finished the previous block before
    // RESULT) and core_done only arrives inside CORE_WAIT.
    a_start_idle: assert property (@(posedge clk) disable iff (!(&rst_n))
        core_start_q |-> !core_busy_i)
        else $fatal(1, "ENGINE CTRL: core START while the core is busy");
    a_done_in_wait: assert property (@(posedge clk) disable iff (!(&rst_n))
        core_done_i || done_e_q |-> in_wait_q)
        else $fatal(1, "ENGINE CTRL: core_done outside CORE_WAIT");
    // D-CP1C: the look-ahead flags are current.
    a_write_lookahead: assert property (@(posedge clk) disable iff (!(&rst_n))
        last_write_q == (in_write_q && word_q == 2'd3) &&
        step_pre_q == (in_write_q && word_q == 2'd2 && ctr_q))
        else $fatal(1, "ENGINE CTRL: last_write_q/step_pre_q differ from the write words");
    // D-CP-MCP: no input of the precomputed values changes on the edge
    // before a load, and the values are current when they are used.
    a_precompute_held: assert property (@(posedge clk) disable iff (!(&rst_n))
        pre_q |-> $stable({completed_q, num_blocks_q}))
        else $fatal(1, "ENGINE CTRL: completed_q/num_blocks_q changed before a precompute load");
    a_wait_long: assert property (@(posedge clk) disable iff (!(&rst_n))
        $rose(in_wait_q) |-> ##1 in_wait_q ##1 in_wait_q)
        else $fatal(1, "ENGINE CTRL: CORE_WAIT shorter than three cycles");
    a_write_long: assert property (@(posedge clk) disable iff (!(&rst_n))
        $rose(in_write_q) |-> ##1 in_write_q ##1 in_write_q)
        else $fatal(1, "ENGINE CTRL: WRITE_BACK shorter than three cycles");
    a_status_next: assert property (@(posedge clk) disable iff (!(&rst_n))
        last_write_q |-> completed_next_q == completed_q + 9'd1 &&
                         last_block_q == ((completed_q + 9'd1) == num_blocks_q))
        else $fatal(1, "ENGINE CTRL: stale precomputed completion count");
    // synopsys translate_on
endmodule

`default_nettype wire
