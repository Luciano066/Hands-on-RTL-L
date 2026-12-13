`timescale 1ns/1ps
`default_nettype none

// Multiblock engine in the sys_clk domain. Its RAM port uses D25: a read
// requested on edge N updates mem_data_i for capture on edge N+1.
// D-W08-RAMIO: every RAM port output comes straight from a flop. Address and
// write data are not gated; mem_en_o/mem_wr_en_o qualify them.
// D-W08-GLUE: the control decisions come from one-hot phase flags, so no
// 3-bit phase decode sits in front of a load enable (since D-CP-R2 the
// phase itself is one-hot, in minisoc_aes_engine_ctrl).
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
// D-CP-R2: every control flop (phase, counters, status, mode flags and all
//   the enable and select copies) lives in minisoc_aes_engine_ctrl, a small
//   hierarchy with its own wire-load model. This module keeps the 128-bit
//   data flops, the 64-bit counter and the core.
// D-CP-OP: the operands of the core input (except input_block_q), of the
//   result and of the CBC feedback stop at least two edges before the load
//   that matters, and get a two-cycle path (asserted below).
// D-CP-MCP: the counter step and carry values are loaded only in CORE_WAIT
//   (precompute copies), when counter_q has not changed for many cycles, and
//   get a two-cycle path from counter_q (asserted below).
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
    logic [127:0] key_q, chaining_q, input_block_q, write_block_q;
    logic [63:0] counter_q;
    // D-CP1C: values precomputed before use (D-CP-MCP).
    logic [31:0] counter_low_next_q, counter_high_next_q;
    logic counter_low_ones_q;

    logic [127:0] core_data_i, core_data_o, output_block;
    logic core_start, core_busy, core_done, core_decrypt;
    logic [3:0] key_ld, input_ld, write_ld, fb_dec_ld, fb_enc_ld;
    logic [15:0] iv_ld;
    logic [7:0] result_ld;
    logic [1:0] counter_ld, precompute;
    logic counter_step, counter_carry;
    logic [3:0] input_in_s, chain_in_s, cbc_dec_s, ctr_out_s;
    logic [1:0] ctr_in_s;

    minisoc_aes_engine_ctrl ctrl (
        .clk(clk), .rst_n(rst_n),
        .cfg_valid_i(cfg_valid_i), .cfg_ready_o(cfg_ready_o), .cfg_i(cfg_i[35:0]),
        .status_valid_o(status_valid_o), .status_ready_i(status_ready_i), .status_o(status_o),
        .mem_en_o(mem_en_o), .mem_wr_en_o(mem_wr_en_o), .mem_addr_o(mem_addr_o),
        .core_busy_i(core_busy), .core_done_i(core_done),
        .core_start_o(core_start), .core_decrypt_o(core_decrypt),
        .counter_low_ones_i(counter_low_ones_q),
        .key_ld_o(key_ld), .iv_ld_o(iv_ld), .input_ld_o(input_ld), .result_ld_o(result_ld),
        .write_ld_o(write_ld), .fb_dec_ld_o(fb_dec_ld), .fb_enc_ld_o(fb_enc_ld),
        .counter_ld_o(counter_ld), .precompute_o(precompute),
        .counter_step_o(counter_step), .counter_carry_o(counter_carry),
        .input_in_s_o(input_in_s), .chain_in_s_o(chain_in_s), .ctr_in_s_o(ctr_in_s),
        .cbc_dec_s_o(cbc_dec_s), .ctr_out_s_o(ctr_out_s)
    );

    assign mem_data_o = write_block_q[127:96];

    // ECB and CBC decrypt: input block. CBC encrypt: input ^ chaining.
    // CTR: chaining (nonce) ^ counter. Result: CBC decrypt ^ chaining,
    // CTR ^ input block. Each slice uses its own select copies (D-CP1A).
    wire [127:0] counter_term = {64'd0, ({32{ctr_in_s[1]}} & counter_q[63:32]),
                                        ({32{ctr_in_s[0]}} & counter_q[31:0])};
    always_comb begin
        for (int s = 0; s < 4; s++) begin
            core_data_i[32*s +: 32] = ({32{input_in_s[s]}} & input_block_q[32*s +: 32]) ^
                                      ({32{chain_in_s[s]}} & chaining_q[32*s +: 32]) ^
                                      counter_term[32*s +: 32];
            output_block[32*s +: 32] = core_data_o[32*s +: 32] ^
                                       ({32{cbc_dec_s[s]}} & chaining_q[32*s +: 32]) ^
                                       ({32{ctr_out_s[s]}} & input_block_q[32*s +: 32]);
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
            if (key_ld[s]) key_q[32*s +: 32] <= cfg_i[228 + 32*s +: 32];
            if (input_ld[s]) input_block_q[32*s +: 32] <= input_shift[32*s +: 32];
        end
        // D-CP-R8: chaining_q takes iv_ld per byte (b); the feedback enables
        // stay per 32-bit slice (b/4).
        for (int b = 0; b < 16; b++) begin
            // A CBC decrypt feeds back the original ciphertext, which the
            // in-place write would otherwise destroy; a CBC encrypt feeds
            // back the result. Both are loaded during WRITE_BACK, after
            // output_block has used the old value.
            if (iv_ld[b]) chaining_q[8*b +: 8] <= cfg_i[100 + 8*b +: 8];
            else if (fb_dec_ld[b/4]) chaining_q[8*b +: 8] <= input_block_q[8*b +: 8];
            else if (fb_enc_ld[b/4]) chaining_q[8*b +: 8] <= core_data_o[8*b +: 8];
        end
        // D-CP-R6: write_block_q takes result_ld per 16 bits (h); the write
        // shift enable stays per 32-bit slice (h/2).
        for (int h = 0; h < 8; h++) begin
            // Loaded on every CORE_WAIT cycle; the last load, when core_done
            // is high, holds the result.
            if (result_ld[h]) write_block_q[16*h +: 16] <= output_block[16*h +: 16];
            else if (write_ld[h/2]) write_block_q[16*h +: 16] <= write_shift[16*h +: 16];
        end
        // D28: use the initial counter on block zero, then increment the
        // entire 64-bit counter modulo 2^64. The low half steps with the
        // write of word 3; the upper half takes the carry one cycle later
        // (REPORT_STATUS). The counter is next read at CORE_START.
        if (counter_ld[0]) counter_q[31:0] <= cfg_i[67:36];
        else if (counter_step) counter_q[31:0] <= counter_low_next_q;
        if (counter_ld[1]) counter_q[63:32] <= cfg_i[99:68];
        else if (counter_carry) counter_q[63:32] <= counter_high_next_q;
        // D-CP-MCP: loaded in CORE_WAIT only, read by the step and carry
        // that close the same block.
        if (precompute[0]) begin
            counter_low_next_q <= counter_q[31:0] + 32'd1;
            counter_low_ones_q <= &counter_q[31:0];
        end
        if (precompute[1]) counter_high_next_q <= counter_q[63:32] + 32'd1;
    end

    // synopsys translate_off
    // D-CP-MCP: counter_q never changes on the edge before a precompute load,
    // and the step and carry use current values.
    a_counter_held: assert property (@(posedge clk) disable iff (!rst_n)
        (|precompute) |-> $stable(counter_q))
        else $fatal(1, "ENGINE: counter_q changed before a precompute load");
    a_counter_next: assert property (@(posedge clk) disable iff (!rst_n)
        counter_step |-> counter_low_next_q == counter_q[31:0] + 32'd1 &&
                         counter_low_ones_q == (&counter_q[31:0]))
        else $fatal(1, "ENGINE: stale precomputed counter step");
    a_carry_next: assert property (@(posedge clk) disable iff (!rst_n)
        counter_carry |-> counter_high_next_q == counter_q[63:32] + 32'd1)
        else $fatal(1, "ENGINE: stale precomputed counter carry");
    // D-CP-OP: the operands with a two-cycle path did not change on the edge
    // before the load that matters: the core acceptance (state), the
    // core_done cycle (result) and every WRITE_BACK load of chaining_q plus
    // the cycle after it (feedback).
    a_state_operands_held: assert property (@(posedge clk) disable iff (!rst_n)
        core_start && !core_busy |->
            $stable({chaining_q, counter_q, input_in_s, chain_in_s, ctr_in_s}))
        else $fatal(1, "ENGINE: a core operand changed before acceptance");
    a_result_operands_held: assert property (@(posedge clk) disable iff (!rst_n)
        core_done |-> $stable({chaining_q, input_block_q, cbc_dec_s, ctr_out_s}))
        else $fatal(1, "ENGINE: a result operand changed before core_done");
    a_feedback_held: assert property (@(posedge clk) disable iff (!rst_n)
        (|{fb_dec_ld, fb_enc_ld}) || $past(|{fb_dec_ld, fb_enc_ld}) |->
            $stable({input_block_q, core_data_o}))
        else $fatal(1, "ENGINE: a chaining feedback source changed around WRITE_BACK");
    // synopsys translate_on
endmodule

`default_nettype wire
