`timescale 1ns/1ps
`default_nettype none

// Multiblock engine in the sys_clk domain. Its RAM port uses D25: a read
// requested on edge N updates mem_data_i for capture on edge N+1.
// D-W08-RAMIO: every RAM port output comes straight from a flop. Address and
// write data are not gated; mem_en_o/mem_wr_en_o qualify them.
// D-W08-GLUE: one-hot copies of phase_q (in_*_q), loaded from phase_d on
// the same edge, drive the control decisions, so no 3-bit phase decode sits
// in front of a load enable. phase_q still drives the next-phase logic.
// D-W08-MODE: the mode and direction are held as decoded flags, so no 3-bit
// mode compare sits in front of the 128-bit selects either. Each block
// operand is an AND-XOR of flops.
//
// Correction plan of the Week 8 report, applied here:
// D-CP1A: every wide load enable and every mode select of the block operands
//   is a flop copy per 32-bit slice (slice s = bits [32*s +: 32]), loaded
//   from the same next-phase or next-mode value as its control flag, so no
//   enable or select drives more than one slice. Assertions check each copy.
//   - CHECK: NUM_BLOCKS and MODE are no longer checked between the mailbox
//     and the acceptance edge. cfg_ok_q and the decoded mode are registered
//     from cfg_i on every cycle and read only in CHECK, the cycle after
//     acceptance, where they hold the accepted configuration. Every
//     operation (an ERROR included) takes one cycle more.
//   - write_block_q loads output_block on every CORE_WAIT cycle; the last
//     load, when core_done is high, holds the result. The CBC feedback into
//     chaining_q moves to WRITE_BACK, after output_block has used the old
//     value. The latency per block does not change.
// D-CP1C: the CTR counter step and its carry, the next completed count and
//   the last-block compare are precomputed on the cycle before their use;
//   last_write_q announces the write of word 3 one cycle ahead.
// D-CP2: the control flops are reset from local release flops, one per
//   branch, released one edge after rst_n rises; assertion stays
//   asynchronous. The core receives the raw rst_n and has its own branch
//   flops, so every branch is released on the same edge.
module minisoc_aes_top (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         cfg_valid_i,
    output logic         cfg_ready_o,
    input  logic [355:0] cfg_i,
    output logic         status_valid_o,
    input  logic         status_ready_i,
    output logic [11:0]  status_o,
    output logic         mem_en_o,
    output logic         mem_wr_en_o,
    output logic [9:0]   mem_addr_o,
    output logic [31:0]  mem_data_o,
    input  logic [31:0]  mem_data_i
);
    localparam logic [2:0] MODE_ECB = 3'b000;
    localparam logic [2:0] MODE_CBC = 3'b001;
    localparam logic [2:0] MODE_CTR = 3'b101;

    // CHECK is last, so the other phases keep their earlier codes.
    typedef enum logic [2:0] {
        IDLE, READ_REQUEST, READ_CAPTURE, CORE_START, CORE_WAIT,
        WRITE_BACK, REPORT_STATUS, CHECK
    } phase_t;
    phase_t phase_q, phase_d;

    logic [127:0] key_q, chaining_q, input_block_q, write_block_q;
    logic [63:0] counter_q;
    logic [8:0] num_blocks_q, completed_q;
    // Mode flags (D-W08-MODE): at most one of cbc_enc_q, cbc_dec_q and
    // ctr_q is set; all clear is ECB. chain_in_q and input_in_q select the
    // core input operands, core_dec_q is the core direction.
    logic cbc_enc_q, cbc_dec_q, ctr_q, chain_in_q, input_in_q, core_dec_q;
    logic mem_en_q, mem_we_q;
    logic [1:0] word_q;
    logic in_idle_q, in_check_q, in_capture_q, in_start_q, in_wait_q, in_write_q, in_report_q;
    logic ctr_carry_q, last_write_q, step_q;

    // D-CP1A: load enable copies (the counter has two slices). in_idle_q
    // itself is left with a single load, cfg_ready_o.
    logic [3:0] key_ld_q, iv_ld_q, input_ld_q, result_ld_q, write_ld_q;
    logic [3:0] fb_dec_ld_q, fb_enc_ld_q;
    logic [1:0] counter_ld_q;
    // D-CP1A: mode select copies, for the core input and the result.
    logic [3:0] input_in_s_q, chain_in_s_q, cbc_dec_s_q, ctr_out_s_q;
    logic [1:0] ctr_in_s_q;

    // D-CP1A (CHECK): registered every cycle from cfg_i, read only in CHECK.
    logic cfg_ok_q, cfg_cbc_enc_q, cfg_cbc_dec_q, cfg_ctr_q;
    logic cfg_chain_in_q, cfg_input_in_q, cfg_core_dec_q;
    logic [8:0] cfg_blocks_q;
    // D-CP1C: values precomputed one cycle before use.
    logic [31:0] counter_low_next_q, counter_high_next_q;
    logic counter_low_ones_q, last_block_q;
    logic [8:0] completed_next_q;

    // D-CP2: reset branches. These flops have no other load than the async
    // reset pins of their branch and cfg_ready_o.
    logic rst_phase_q, rst_load_q, rst_count_q, rst_mode_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_phase_q <= 1'b0;
            rst_load_q <= 1'b0;
            rst_count_q <= 1'b0;
            rst_mode_q <= 1'b0;
        end else begin
            rst_phase_q <= 1'b1;
            rst_load_q <= 1'b1;
            rst_count_q <= 1'b1;
            rst_mode_q <= 1'b1;
        end
    end

    wire [31:0] requested_blocks = cfg_i[35:4];
    wire [2:0] requested_mode = cfg_i[3:1];
    wire requested_decrypt = cfg_i[0];
    wire requested_cbc = requested_mode == MODE_CBC;
    wire requested_ctr = requested_mode == MODE_CTR;
    wire valid_count = requested_blocks >= 32'd1 && requested_blocks <= 32'd256;
    wire valid_mode = requested_mode == MODE_ECB || requested_cbc || requested_ctr;

    logic [127:0] core_data_i, core_data_o, output_block;
    logic core_start, core_busy, core_done, core_decrypt;

    // The branch flop keeps READY low until the engine flops leave reset.
    assign cfg_ready_o = rst_phase_q && in_idle_q;
    assign status_valid_o = in_report_q;
    // mem_en_q/mem_we_q equal (phase_q is READ_REQUEST or WRITE_BACK) and
    // (phase_q is WRITE_BACK): they are loaded from phase_d on the same edge.
    assign mem_en_o = mem_en_q;
    assign mem_wr_en_o = mem_we_q;
    // The largest active block index is 255. completed_q retains the ninth
    // bit for reporting 256 after the last write, when there is no new access.
    assign mem_addr_o = {completed_q[7:0], word_q};
    assign mem_data_o = write_block_q[127:96];

    // Next phase. The control blocks below only add the side effects.
    always_comb begin
        phase_d = phase_q;
        case (phase_q)
            IDLE: if (cfg_valid_i) phase_d = CHECK;
            CHECK: phase_d = cfg_ok_q ? READ_REQUEST : REPORT_STATUS;
            READ_REQUEST: phase_d = READ_CAPTURE;
            READ_CAPTURE: phase_d = (word_q == 2'd3) ? CORE_START : READ_REQUEST;
            CORE_START: if (!core_busy) phase_d = CORE_WAIT;
            CORE_WAIT: if (core_done) phase_d = WRITE_BACK;
            WRITE_BACK: if (last_write_q) phase_d = REPORT_STATUS;
            REPORT_STATUS: if (status_ready_i) phase_d = status_o[0] ? READ_REQUEST : IDLE;
            default: phase_d = IDLE;
        endcase
    end

    // The core ignores start_i while busy, and CORE_START waits for !core_busy.
    assign core_start = in_start_q;
    assign core_decrypt = core_dec_q;
    // ECB and CBC decrypt: input block. CBC encrypt: input ^ chaining.
    // CTR: chaining (nonce) ^ counter. Result: CBC decrypt ^ chaining,
    // CTR ^ input block. Each slice uses its own select copies (D-CP1A).
    wire [127:0] counter_term = {64'd0, ({32{ctr_in_s_q[1]}} & counter_q[63:32]),
                                        ({32{ctr_in_s_q[0]}} & counter_q[31:0])};
    always_comb begin
        for (int s = 0; s < 4; s++) begin
            core_data_i[32*s +: 32] = ({32{input_in_s_q[s]}} & input_block_q[32*s +: 32]) ^
                                      ({32{chain_in_s_q[s]}} & chaining_q[32*s +: 32]) ^
                                      counter_term[32*s +: 32];
            output_block[32*s +: 32] = core_data_o[32*s +: 32] ^
                                       ({32{cbc_dec_s_q[s]}} & chaining_q[32*s +: 32]) ^
                                       ({32{ctr_out_s_q[s]}} & input_block_q[32*s +: 32]);
        end
    end

    minisoc_aes_core core (
        .clk(clk), .rst_n(rst_n), .start_i(core_start), .decrypt_i(core_decrypt),
        .key_i(key_q), .data_i(core_data_i), .busy_o(core_busy),
        .done_o(core_done), .data_o(core_data_o)
    );

    // Data flops: no reset (D-W08-RST). Each one is written before it is
    // used in an accepted operation; the RAM port qualifies what it shows.
    // D-W08-CFG: key, IV and counter track cfg_i throughout IDLE, so the
    // acceptance edge captures them without a check in the load enable.
    wire [127:0] input_shift = {input_block_q[95:0], mem_data_i};
    wire [127:0] write_shift = {write_block_q[95:0], 32'd0};
    always_ff @(posedge clk) begin
        for (int s = 0; s < 4; s++) begin
            if (key_ld_q[s]) key_q[32*s +: 32] <= cfg_i[228 + 32*s +: 32];
            // A CBC decrypt feeds back the original ciphertext, which the
            // in-place write would otherwise destroy; a CBC encrypt feeds
            // back the result. Both are loaded during WRITE_BACK.
            if (iv_ld_q[s]) chaining_q[32*s +: 32] <= cfg_i[100 + 32*s +: 32];
            else if (fb_dec_ld_q[s]) chaining_q[32*s +: 32] <= input_block_q[32*s +: 32];
            else if (fb_enc_ld_q[s]) chaining_q[32*s +: 32] <= core_data_o[32*s +: 32];
            if (input_ld_q[s]) input_block_q[32*s +: 32] <= input_shift[32*s +: 32];
            if (result_ld_q[s]) write_block_q[32*s +: 32] <= output_block[32*s +: 32];
            else if (write_ld_q[s]) write_block_q[32*s +: 32] <= write_shift[32*s +: 32];
        end
        // D28: use the initial counter on block zero, then increment the
        // entire 64-bit counter modulo 2^64. The low half steps with the
        // write of word 3; the upper half takes the carry one cycle later
        // (REPORT_STATUS). The counter is next read at CORE_START.
        if (counter_ld_q[0]) counter_q[31:0] <= cfg_i[67:36];
        else if (step_q) counter_q[31:0] <= counter_low_next_q;
        if (counter_ld_q[1]) counter_q[63:32] <= cfg_i[99:68];
        else if (ctr_carry_q) counter_q[63:32] <= counter_high_next_q;

        // D-CP1C: counter_q and completed_q never change on two consecutive
        // edges before a step, a carry or a status update reads these.
        counter_low_next_q <= counter_q[31:0] + 32'd1;
        counter_high_next_q <= counter_q[63:32] + 32'd1;
        counter_low_ones_q <= &counter_q[31:0];
        completed_next_q <= completed_q + 9'd1;
        last_block_q <= (completed_q + 9'd1) == num_blocks_q;

        // D-CP1A (CHECK): the configuration of the previous cycle.
        cfg_ok_q <= valid_count && valid_mode;
        cfg_blocks_q <= requested_blocks[8:0];
        cfg_cbc_enc_q <= requested_cbc && !requested_decrypt;
        cfg_cbc_dec_q <= requested_cbc && requested_decrypt;
        cfg_ctr_q <= requested_ctr;
        cfg_chain_in_q <= (requested_cbc && !requested_decrypt) || requested_ctr;
        cfg_input_in_q <= !requested_ctr;
        cfg_core_dec_q <= requested_decrypt && !requested_ctr;
    end

    // Control flops: asynchronous reset, one branch per block (D-CP2).
    // Phase, its one-hot flags and the RAM strobes.
    always_ff @(posedge clk or negedge rst_phase_q) begin
        if (!rst_phase_q) begin
            phase_q <= IDLE;
            in_idle_q <= 1;
            in_check_q <= 0;
            in_capture_q <= 0;
            in_start_q <= 0;
            in_wait_q <= 0;
            in_write_q <= 0;
            in_report_q <= 0;
            mem_en_q <= 0;
            mem_we_q <= 0;
        end else begin
            phase_q <= phase_d;
            in_idle_q <= (phase_d == IDLE);
            in_check_q <= (phase_d == CHECK);
            in_capture_q <= (phase_d == READ_CAPTURE);
            in_start_q <= (phase_d == CORE_START);
            in_wait_q <= (phase_d == CORE_WAIT);
            in_write_q <= (phase_d == WRITE_BACK);
            in_report_q <= (phase_d == REPORT_STATUS);
            mem_en_q <= (phase_d == READ_REQUEST) || (phase_d == WRITE_BACK);
            mem_we_q <= (phase_d == WRITE_BACK);
        end
    end

    // D-CP1A: load enables per slice, from the same phase_d as the flags.
    always_ff @(posedge clk or negedge rst_load_q) begin
        if (!rst_load_q) begin
            key_ld_q <= '1;
            iv_ld_q <= '1;
            counter_ld_q <= '1;
            input_ld_q <= '0;
            result_ld_q <= '0;
            write_ld_q <= '0;
            fb_dec_ld_q <= '0;
            fb_enc_ld_q <= '0;
        end else begin
            key_ld_q <= {4{phase_d == IDLE}};
            iv_ld_q <= {4{phase_d == IDLE}};
            counter_ld_q <= {2{phase_d == IDLE}};
            input_ld_q <= {4{phase_d == READ_CAPTURE}};
            result_ld_q <= {4{phase_d == CORE_WAIT}};
            write_ld_q <= {4{phase_d == WRITE_BACK}};
            // The mode flags only change in CHECK, never next to WRITE_BACK.
            fb_dec_ld_q <= {4{phase_d == WRITE_BACK && cbc_dec_q}};
            fb_enc_ld_q <= {4{phase_d == WRITE_BACK && cbc_enc_q}};
        end
    end

    // Block count, word index, status and the counter step.
    always_ff @(posedge clk or negedge rst_count_q) begin
        if (!rst_count_q) begin
            num_blocks_q <= 0;
            completed_q <= 0;
            word_q <= 0;
            status_o <= 0;
            last_write_q <= 0;
            step_q <= 0;
            ctr_carry_q <= 0;
        end else begin
            // WRITE_BACK always runs words 0..3 on consecutive cycles.
            last_write_q <= in_write_q && word_q == 2'd2;
            step_q <= in_write_q && word_q == 2'd2 && ctr_q;
            ctr_carry_q <= step_q && counter_low_ones_q;
            if (in_check_q) begin
                completed_q <= 0;
                word_q <= 0;
                if (cfg_ok_q) num_blocks_q <= cfg_blocks_q;
                else status_o <= {9'd0, 3'b100};
            end
            if (in_capture_q) word_q <= word_q + 2'd1;
            if (in_write_q) word_q <= word_q + 2'd1;
            if (last_write_q) begin
                completed_q <= completed_next_q;
                status_o <= {completed_next_q, (last_block_q ? 3'b010 : 3'b001)};
            end
        end
    end

    // Mode flags and their slice copies, loaded in CHECK when it accepts.
    always_ff @(posedge clk or negedge rst_mode_q) begin
        if (!rst_mode_q) begin
            cbc_enc_q <= 0;
            cbc_dec_q <= 0;
            ctr_q <= 0;
            chain_in_q <= 0;
            input_in_q <= 1;
            core_dec_q <= 0;
            input_in_s_q <= '1;
            chain_in_s_q <= '0;
            ctr_in_s_q <= '0;
            cbc_dec_s_q <= '0;
            ctr_out_s_q <= '0;
        end else if (in_check_q && cfg_ok_q) begin
            cbc_enc_q <= cfg_cbc_enc_q;
            cbc_dec_q <= cfg_cbc_dec_q;
            ctr_q <= cfg_ctr_q;
            chain_in_q <= cfg_chain_in_q;
            input_in_q <= cfg_input_in_q;
            core_dec_q <= cfg_core_dec_q;
            input_in_s_q <= {4{cfg_input_in_q}};
            chain_in_s_q <= {4{cfg_chain_in_q}};
            ctr_in_s_q <= {2{cfg_ctr_q}};
            cbc_dec_s_q <= {4{cfg_cbc_dec_q}};
            ctr_out_s_q <= {4{cfg_ctr_q}};
        end
    end

    // synopsys translate_off
    a_phase_flags: assert property (@(posedge clk) disable iff (!rst_n)
        {in_idle_q, in_check_q, in_capture_q, in_start_q, in_wait_q, in_write_q, in_report_q} ==
        {phase_q == IDLE, phase_q == CHECK, phase_q == READ_CAPTURE, phase_q == CORE_START,
         phase_q == CORE_WAIT, phase_q == WRITE_BACK, phase_q == REPORT_STATUS})
        else $fatal(1, "ENGINE: one-hot phase flags differ from phase_q");
    a_mode_flags: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot0({cbc_enc_q, cbc_dec_q, ctr_q}) &&
        chain_in_q == (cbc_enc_q || ctr_q) && input_in_q == !ctr_q &&
        !(core_dec_q && (ctr_q || cbc_enc_q)) && (cbc_dec_q -> core_dec_q))
        else $fatal(1, "ENGINE: inconsistent mode flags");
    // D-CP1A: every copy equals the flag it replaces.
    a_load_copies: assert property (@(posedge clk) disable iff (!rst_n)
        key_ld_q == {4{in_idle_q}} && iv_ld_q == {4{in_idle_q}} &&
        counter_ld_q == {2{in_idle_q}} && input_ld_q == {4{in_capture_q}} &&
        result_ld_q == {4{in_wait_q}} && write_ld_q == {4{in_write_q}} &&
        fb_dec_ld_q == {4{in_write_q && cbc_dec_q}} &&
        fb_enc_ld_q == {4{in_write_q && cbc_enc_q}})
        else $fatal(1, "ENGINE: a load enable copy differs from its phase flag");
    a_mode_copies: assert property (@(posedge clk) disable iff (!rst_n)
        input_in_s_q == {4{input_in_q}} && chain_in_s_q == {4{chain_in_q}} &&
        ctr_in_s_q == {2{ctr_q}} && cbc_dec_s_q == {4{cbc_dec_q}} &&
        ctr_out_s_q == {4{ctr_q}})
        else $fatal(1, "ENGINE: a mode select copy differs from its flag");
    // write_block_q holds the result when CORE_WAIT ends because core_done
    // only arrives inside CORE_WAIT.
    a_done_in_wait: assert property (@(posedge clk) disable iff (!rst_n)
        core_done |-> in_wait_q)
        else $fatal(1, "ENGINE: core_done outside CORE_WAIT");
    // D-CP1C: the look-ahead flags and the precomputed values are current.
    a_write_lookahead: assert property (@(posedge clk) disable iff (!rst_n)
        last_write_q == (in_write_q && word_q == 2'd3) && step_q == (last_write_q && ctr_q))
        else $fatal(1, "ENGINE: last_write_q/step_q differ from the write of word 3");
    a_counter_next: assert property (@(posedge clk) disable iff (!rst_n)
        step_q |-> counter_low_next_q == counter_q[31:0] + 32'd1 &&
                   counter_low_ones_q == (&counter_q[31:0]))
        else $fatal(1, "ENGINE: stale precomputed counter step");
    a_carry_next: assert property (@(posedge clk) disable iff (!rst_n)
        ctr_carry_q |-> counter_high_next_q == counter_q[63:32] + 32'd1)
        else $fatal(1, "ENGINE: stale precomputed counter carry");
    a_status_next: assert property (@(posedge clk) disable iff (!rst_n)
        last_write_q |-> completed_next_q == completed_q + 9'd1 &&
                         last_block_q == ((completed_q + 9'd1) == num_blocks_q))
        else $fatal(1, "ENGINE: stale precomputed completion count");
    // synopsys translate_on
endmodule

`default_nettype wire
