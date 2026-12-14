`timescale 1ns/1ps
`default_nettype none

// D-CP-R9: one 32-bit slice of the engine data (slice s = bits [32*s +: 32]):
// key, input block, chaining value and write block, with the operands of the
// core input and of the result. A small hierarchy, so its nets get a small
// wire-load model. Every control input is a flop of the engine control,
// registered once more here (one gate at most); the local copies drive at
// most 32 loads. The mode copies follow the control flags one cycle later
// (they only change in CHECK).
// D-CP-R10: each wide load enable has two copies, one per 16-bit half
// (index h = bit / 16), so no copy drives more than 16 flops; cfg_c is
// {chain hi, chain lo, key hi, key lo}.
// - Core input: ECB and CBC decrypt, input block; CBC encrypt, input ^
//   chaining; CTR, chaining (nonce) ^ counter.
// - Result: core result, ^ chaining (CBC decrypt), ^ input block (CTR).
// - The input block shifts in the RAM words (slice 0 takes mem_data_i, slice
//   s takes slice s-1); the write block shifts out to the RAM (slice 3 is the
//   RAM write data, slice 0 takes zero).
// - CBC feedback, during WRITE (after the result used the old value):
//   decrypt, the input block (the original ciphertext); encrypt, the result.
module minisoc_aes_block_slice (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        load_cfg_i,
    input  logic        capture_i,
    input  logic        result_i,
    input  logic        write_i,
    input  logic        fb_dec_i,
    input  logic        fb_enc_i,
    input  logic        mode_enc_i,
    input  logic        mode_dec_i,
    input  logic        mode_ctr_i,
    input  logic [31:0] key_cfg_i,
    input  logic [31:0] iv_cfg_i,
    input  logic [31:0] input_prev_i,
    input  logic [31:0] write_prev_i,
    input  logic [31:0] counter_i,
    input  logic [31:0] core_result_i,
    output logic [31:0] key_o,
    output logic [31:0] input_o,
    output logic [31:0] write_o,
    output logic [31:0] core_in_o
);
    logic [31:0] key_q, input_q, chain_q, write_q, result_block;
    logic [3:0] cfg_c;
    logic [1:0] sh_c, res_c, wr_c, fbd_c, fbe_c;
    logic mode_enc_q, mode_dec_q, mode_ctr_q;
    logic rst_q;

    // D-CP2: local reset branch.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            cfg_c <= '0;
            {sh_c, res_c, wr_c, fbd_c, fbe_c} <= '0;
            {mode_enc_q, mode_dec_q, mode_ctr_q} <= '0;
        end else begin
            cfg_c <= {4{load_cfg_i}};
            sh_c <= {2{capture_i}};
            res_c <= {2{result_i}};
            wr_c <= {2{write_i}};
            fbd_c <= {2{fb_dec_i}};
            fbe_c <= {2{fb_enc_i}};
            mode_enc_q <= mode_enc_i;
            mode_dec_q <= mode_dec_i;
            mode_ctr_q <= mode_ctr_i;
        end
    end

    assign key_o = key_q;
    assign input_o = input_q;
    assign write_o = write_q;
    // D-W08-MODE: each operand is an AND-XOR of flops.
    assign core_in_o = ({32{!mode_ctr_q}} & input_q) ^
                       ({32{mode_enc_q || mode_ctr_q}} & chain_q) ^
                       ({32{mode_ctr_q}} & counter_i);
    assign result_block = core_result_i ^ ({32{mode_dec_q}} & chain_q) ^
                          ({32{mode_ctr_q}} & input_q);

    // Data flops: no reset (D-W08-RST). Each one is written before it is
    // used in an accepted operation; the RAM port qualifies what it shows.
    always_ff @(posedge clk) begin
        for (integer i = 0; i < 32; i = i + 1) begin
            if (cfg_c[i / 16]) key_q[i] <= key_cfg_i[i];
            if (cfg_c[2 + i / 16]) chain_q[i] <= iv_cfg_i[i];
            else if (fbd_c[i / 16]) chain_q[i] <= input_q[i];
            else if (fbe_c[i / 16]) chain_q[i] <= core_result_i[i];
            if (sh_c[i / 16]) input_q[i] <= input_prev_i[i];
            if (res_c[i / 16]) write_q[i] <= result_block[i];
            else if (wr_c[i / 16]) write_q[i] <= write_prev_i[i];
        end
    end
endmodule

// D-CP-R9: the 64-bit CTR counter, with the values precomputed in CORE_WAIT
// (D-CP1C, D-CP-MCP): the step of the low half and its all-ones flag, and
// the step of the upper half. A small hierarchy; the control inputs are
// flops of the engine control, registered once more here.
// D28: the initial counter is used on block zero, then the whole 64-bit
// counter increments modulo 2^64. The low half steps with the write of
// word 3; the upper half takes the carry one cycle later (REPORT).
module minisoc_aes_counter (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [1:0]  load_i,
    input  logic [1:0]  wait_i,
    input  logic        step_i,
    input  logic [63:0] cfg_i,
    output logic [63:0] count_o
);
    logic [63:0] count_q;
    logic [31:0] low_next_q, high_next_q;
    logic ones_q;
    logic [1:0] ld_c, pre_c;
    logic step_c, carry_c;
    logic rst_q;

    // D-CP2: local reset branch.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            ld_c <= '0;
            pre_c <= '0;
            step_c <= 1'b0;
            carry_c <= 1'b0;
        end else begin
            ld_c <= load_i;
            pre_c <= wait_i;
            step_c <= step_i;
            carry_c <= step_c && ones_q;
        end
    end

    assign count_o = count_q;

    // Data flops: no reset (D-W08-RST).
    always_ff @(posedge clk) begin
        if (ld_c[0]) count_q[31:0] <= cfg_i[31:0];
        else if (step_c) count_q[31:0] <= low_next_q;
        if (ld_c[1]) count_q[63:32] <= cfg_i[63:32];
        else if (carry_c) count_q[63:32] <= high_next_q;
        // D-CP-MCP: loaded in CORE_WAIT and LOAD only, read by the step and
        // carry that close the same block.
        if (pre_c[0]) begin
            low_next_q <= count_q[31:0] + 32'd1;
            ones_q <= &count_q[31:0];
        end
        if (pre_c[1]) high_next_q <= count_q[63:32] + 32'd1;
    end
endmodule

// D-CP-R12: release tree of the engine reset, in a small hierarchy. rst_n
// (the engine reset synchronizer, outside the engine) drives one flop,
// root_q; root_q drives the N copies, all inside this block; each copy
// drives at most four local reset flops of the engine (the rst_q of a
// slice, a reset branch of a control). Before, rst_n reached the 28 local
// reset flops through a buffer tree inside the engine, whose nets the
// library costs with the engine's large wire-load model; the recovery check
// of those flops was the worst path at /1. Assertion stays asynchronous
// through the tree; release takes two more edges.
module minisoc_aes_reset_fan #(parameter int N = 9) (
    input  logic         clk,
    input  logic         rst_n,
    output logic [N-1:0] rst_o
);
    logic root_q;
    logic [N-1:0] copy_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) root_q <= 1'b0;
        else root_q <= 1'b1;
    end

    always_ff @(posedge clk or negedge root_q) begin
        if (!root_q) copy_q <= '0;
        else copy_q <= '1;
    end

    assign rst_o = copy_q;
endmodule

// Multiblock engine in the sys_clk domain. Its RAM port uses D25: a read
// requested on edge N updates mem_data_i; the engine captures it on edge N+2
// (D-CP-R9; the RAM holds it until the next read, two edges later).
// D-W08-RAMIO: every RAM port output comes straight from a flop. Address and
// write data are not gated; mem_en_o/mem_wr_en_o qualify them.
// D-W08-GLUE / D-W08-MODE: one-hot phase and decoded mode flags (in
// minisoc_aes_engine_ctrl), so no compare sits in front of a load or select.
//
// D-CP-R9 (round 9 of the Week 8 correction plan): the 2 GHz target (/1)
// failed on the paths that cross a large hierarchy, whose nets the library
// costs with a large wire-load model (default_wire_load_mode "enclosed").
// This module only connects small hierarchies: the control, four block
// slices, the counter and the core. Every net between them leaves a flop
// and ends at a flop, at most through one gate, with a few loads; the wide
// data paths between them get the multicycle paths listed in the
// constraints, each checked by an assertion below:
// - configuration: the slices, the counter and the control load cfg_i on
//   the acceptance edge, at least four edges after the mailbox settled it;
// - core operands: the core captures data_i three edges and key_i five
//   edges after the START edge; they last changed on the START edge;
// - result and feedback: the core result settles three edges before LOAD
//   and before every WRITE load of the chaining value.
// D-CP-R12: rst_n only reaches rst_fan; each block takes its reset from
// one copy (the control three, the core four), so every reset net between
// hierarchies drives at most four flops. The local reset flops of every
// block rise together on the third edge after rst_n rises (the first,
// before).
// Contract: cfg_valid_i/cfg_i are held until cfg_ready_o (standard
// valid/ready, READY one cycle, four edges after VALID is seen).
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
    logic [127:0] key, core_data_i, core_data_o;
    logic [31:0] input0, input1, input2, input3, write0, write1, write2, write3;
    logic [63:0] count;
    logic core_start, core_busy, core_done, core_decrypt;
    logic [3:0] load_cfg, capture, result, write, fb_dec, fb_enc;
    logic [3:0] mode_enc, mode_dec, mode_ctr;
    logic [1:0] ctr_load, ctr_wait;
    logic ctr_step;
    // D-CP-R12 copies: [2:0] control (three branches each), [3] counter,
    // blk0 and blk1, [4] blk2 and blk3, [8:5] core (control, key expansion
    // twice, state slices).
    logic [8:0] rst_c;

    minisoc_aes_reset_fan #(.N(9)) rst_fan (.clk(clk), .rst_n(rst_n), .rst_o(rst_c));

    minisoc_aes_engine_ctrl ctrl (
        .clk(clk), .rst_n(rst_c[2:0]),
        .cfg_valid_i(cfg_valid_i), .cfg_ready_o(cfg_ready_o), .cfg_i(cfg_i[35:0]),
        .status_valid_o(status_valid_o), .status_ready_i(status_ready_i), .status_o(status_o),
        .mem_en_o(mem_en_o), .mem_wr_en_o(mem_wr_en_o), .mem_addr_o(mem_addr_o),
        .core_busy_i(core_busy), .core_done_i(core_done),
        .core_start_o(core_start), .core_decrypt_o(core_decrypt),
        .load_cfg_o(load_cfg), .capture_o(capture), .result_o(result), .write_o(write),
        .fb_dec_o(fb_dec), .fb_enc_o(fb_enc),
        .mode_enc_o(mode_enc), .mode_dec_o(mode_dec), .mode_ctr_o(mode_ctr),
        .ctr_load_o(ctr_load), .ctr_wait_o(ctr_wait), .ctr_step_o(ctr_step)
    );

    // Instance names ctr, blk0..blk3, core are used by the constraints.
    minisoc_aes_counter ctr (
        .clk(clk), .rst_n(rst_c[3]), .load_i(ctr_load), .wait_i(ctr_wait), .step_i(ctr_step),
        .cfg_i(cfg_i[99:36]), .count_o(count)
    );

    // Key from cfg_i[228+32s +: 32], IV from cfg_i[100+32s +: 32]; the counter
    // occupies the low 64 bits of the CTR block (slices 0 and 1).
    minisoc_aes_block_slice blk0 (
        .clk(clk), .rst_n(rst_c[3]), .load_cfg_i(load_cfg[0]), .capture_i(capture[0]),
        .result_i(result[0]), .write_i(write[0]), .fb_dec_i(fb_dec[0]), .fb_enc_i(fb_enc[0]),
        .mode_enc_i(mode_enc[0]), .mode_dec_i(mode_dec[0]), .mode_ctr_i(mode_ctr[0]),
        .key_cfg_i(cfg_i[259:228]), .iv_cfg_i(cfg_i[131:100]),
        .input_prev_i(mem_data_i), .write_prev_i(32'd0), .counter_i(count[31:0]),
        .core_result_i(core_data_o[31:0]),
        .key_o(key[31:0]), .input_o(input0), .write_o(write0), .core_in_o(core_data_i[31:0])
    );
    minisoc_aes_block_slice blk1 (
        .clk(clk), .rst_n(rst_c[3]), .load_cfg_i(load_cfg[1]), .capture_i(capture[1]),
        .result_i(result[1]), .write_i(write[1]), .fb_dec_i(fb_dec[1]), .fb_enc_i(fb_enc[1]),
        .mode_enc_i(mode_enc[1]), .mode_dec_i(mode_dec[1]), .mode_ctr_i(mode_ctr[1]),
        .key_cfg_i(cfg_i[291:260]), .iv_cfg_i(cfg_i[163:132]),
        .input_prev_i(input0), .write_prev_i(write0), .counter_i(count[63:32]),
        .core_result_i(core_data_o[63:32]),
        .key_o(key[63:32]), .input_o(input1), .write_o(write1), .core_in_o(core_data_i[63:32])
    );
    minisoc_aes_block_slice blk2 (
        .clk(clk), .rst_n(rst_c[4]), .load_cfg_i(load_cfg[2]), .capture_i(capture[2]),
        .result_i(result[2]), .write_i(write[2]), .fb_dec_i(fb_dec[2]), .fb_enc_i(fb_enc[2]),
        .mode_enc_i(mode_enc[2]), .mode_dec_i(mode_dec[2]), .mode_ctr_i(mode_ctr[2]),
        .key_cfg_i(cfg_i[323:292]), .iv_cfg_i(cfg_i[195:164]),
        .input_prev_i(input1), .write_prev_i(write1), .counter_i(32'd0),
        .core_result_i(core_data_o[95:64]),
        .key_o(key[95:64]), .input_o(input2), .write_o(write2), .core_in_o(core_data_i[95:64])
    );
    minisoc_aes_block_slice blk3 (
        .clk(clk), .rst_n(rst_c[4]), .load_cfg_i(load_cfg[3]), .capture_i(capture[3]),
        .result_i(result[3]), .write_i(write[3]), .fb_dec_i(fb_dec[3]), .fb_enc_i(fb_enc[3]),
        .mode_enc_i(mode_enc[3]), .mode_dec_i(mode_dec[3]), .mode_ctr_i(mode_ctr[3]),
        .key_cfg_i(cfg_i[355:324]), .iv_cfg_i(cfg_i[227:196]),
        .input_prev_i(input2), .write_prev_i(write2), .counter_i(32'd0),
        .core_result_i(core_data_o[127:96]),
        .key_o(key[127:96]), .input_o(input3), .write_o(write3), .core_in_o(core_data_i[127:96])
    );

    assign mem_data_o = write3;

    minisoc_aes_core core (
        .clk(clk), .rst_n(rst_c[8:5]), .start_i(core_start), .decrypt_i(core_decrypt),
        .key_i(key), .data_i(core_data_i), .busy_o(core_busy),
        .done_o(core_done), .data_o(core_data_o)
    );

    // synopsys translate_off
    wire [127:0] input_all = {input3, input2, input1, input0};
    wire [127:0] chain_all = {blk3.chain_q, blk2.chain_q, blk1.chain_q, blk0.chain_q};
    wire [11:0] modes_all = {blk3.mode_enc_q, blk3.mode_dec_q, blk3.mode_ctr_q,
                             blk2.mode_enc_q, blk2.mode_dec_q, blk2.mode_ctr_q,
                             blk1.mode_enc_q, blk1.mode_dec_q, blk1.mode_ctr_q,
                             blk0.mode_enc_q, blk0.mode_dec_q, blk0.mode_ctr_q};
    // D-CP-R9: every slice and counter copy equals the control flag it
    // replaces (one cycle later for the registered mode flags).
    a_slice_copies: assert property (@(posedge clk) disable iff (!rst_n)
        {blk3.cfg_c, blk2.cfg_c, blk1.cfg_c, blk0.cfg_c} == {16{ctrl.rdy_q}} &&
        {blk3.sh_c, blk2.sh_c, blk1.sh_c, blk0.sh_c} == {8{$past(ctrl.in_capture_q)}} &&
        {blk3.res_c, blk2.res_c, blk1.res_c, blk0.res_c} == {8{ctrl.in_load_q}} &&
        {blk3.wr_c, blk2.wr_c, blk1.wr_c, blk0.wr_c} == {8{ctrl.in_write_q}} &&
        {blk3.fbd_c, blk2.fbd_c, blk1.fbd_c, blk0.fbd_c} == {8{ctrl.in_write_q && ctrl.cbc_dec_q}} &&
        {blk3.fbe_c, blk2.fbe_c, blk1.fbe_c, blk0.fbe_c} == {8{ctrl.in_write_q && ctrl.cbc_enc_q}} &&
        modes_all == {4{$past({ctrl.cbc_enc_q, ctrl.cbc_dec_q, ctrl.ctr_q})}})
        else $fatal(1, "ENGINE: a block slice copy differs from its control flag");
    a_counter_copies: assert property (@(posedge clk) disable iff (!rst_n)
        ctr.ld_c == {2{ctrl.rdy_q}} && ctr.pre_c == {2{$past(ctrl.in_wait_q)}} &&
        ctr.step_c == (ctrl.last_write_q && ctrl.ctr_q))
        else $fatal(1, "ENGINE: a counter copy differs from its control flag");
    // Configuration multicycle: valid/data held up to the acceptance edge.
    a_cfg_held: assert property (@(posedge clk) disable iff (!rst_n)
        ctrl.rdy_q |-> cfg_valid_i && $stable(cfg_i))
        else $fatal(1, "ENGINE: configuration changed before its acceptance");
    // D-CP-MCP: the counter never changes on the edge before a precompute
    // load, and the step and carry use current values.
    a_counter_held: assert property (@(posedge clk) disable iff (!rst_n)
        (|ctr.pre_c) |-> $stable(count))
        else $fatal(1, "ENGINE: the counter changed before a precompute load");
    a_counter_next: assert property (@(posedge clk) disable iff (!rst_n)
        ctr.step_c |-> ctr.low_next_q == count[31:0] + 32'd1 && ctr.ones_q == (&count[31:0]))
        else $fatal(1, "ENGINE: stale precomputed counter step");
    a_carry_next: assert property (@(posedge clk) disable iff (!rst_n)
        ctr.carry_c |-> ctr.high_next_q == count[63:32] + 32'd1)
        else $fatal(1, "ENGINE: stale precomputed counter carry");
    // Two-cycle paths (D-CP-OP, D-CP-R9). State and key: no operand changes
    // between the START edge and the key capture (START + 5). Result: none
    // on the edge before the end of LOAD. Feedback: none on the edge before
    // each WRITE load of the chaining value.
    a_core_operands_held: assert property (@(posedge clk) disable iff (!rst_n)
        core_start |-> ##2 $stable({core_data_i, key, core_decrypt}) [*4])
        else $fatal(1, "ENGINE: a core operand changed before its capture");
    a_result_operands_held: assert property (@(posedge clk) disable iff (!rst_n)
        ctrl.in_load_q |-> $stable({core_data_o, chain_all, input_all, modes_all}))
        else $fatal(1, "ENGINE: a result operand changed before LOAD");
    a_feedback_held: assert property (@(posedge clk) disable iff (!rst_n)
        ctrl.in_write_q |-> $stable({input_all, core_data_o}))
        else $fatal(1, "ENGINE: a chaining feedback source changed around WRITE_BACK");
    // RAM read: captured two edges after the read; no read in between.
    a_ram_held: assert property (@(posedge clk) disable iff (!rst_n)
        blk0.sh_c[0] |-> $stable(mem_data_i))
        else $fatal(1, "ENGINE: RAM read data changed before its capture");
    // synopsys translate_on
endmodule

`default_nettype wire
