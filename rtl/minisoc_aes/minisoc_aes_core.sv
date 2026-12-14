`timescale 1ns/1ps
`default_nettype none

// D-CP-R9: one 32-bit slice of the core state (slice s = bits [32*s +: 32]):
// state_q and the published result. A small hierarchy, so its nets get a
// small wire-load model; the load enables are local flop copies of the
// control look-ahead flops (one gate at most between hierarchies):
// - ld_c: acceptance of the core, so state_q loads data_i three edges after
//   the start_i sample;
// - cm_c: the cycle that closes a window (every window commits);
// - fn_c: the same, for the final window only.
// D-CP-R12: state_q drives the round datapath through state_o, a net of
// the core (its large wire-load model). hold_q is a local copy that only
// feeds the hold term of the next value, so the hold loop stays inside
// this slice. Both load the same next value on every edge (the state
// multicycle of the constraints covers both).
module minisoc_aes_state_slice (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        load_i,
    input  logic        commit_i,
    input  logic        final_i,
    input  logic [31:0] data_i,
    input  logic [31:0] round_i,
    output logic [31:0] state_o,
    output logic [31:0] result_o
);
    logic [31:0] state_q, hold_q, state_d, result_q;
    logic [1:0] ld_c, cm_c;
    logic fn_c;
    logic rst_q;

    // D-CP2: local reset branch.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            ld_c <= '0;
            cm_c <= '0;
            fn_c <= 1'b0;
        end else begin
            ld_c <= {2{load_i}};
            cm_c <= {2{commit_i}};
            fn_c <= final_i;
        end
    end

    assign state_o = state_q;
    assign result_o = result_q;

    always_comb begin
        for (int h = 0; h < 2; h++) begin
            if (ld_c[h]) state_d[16*h +: 16] = data_i[16*h +: 16];
            else if (cm_c[h]) state_d[16*h +: 16] = round_i[16*h +: 16];
            else state_d[16*h +: 16] = hold_q[16*h +: 16];
        end
    end

    // Data flops: no reset (D-W08-RST). state_q is loaded on acceptance
    // before any use; the result is meaningful only when done_o pulses.
    always_ff @(posedge clk) begin
        state_q <= state_d;
        hold_q <= state_d;
        // Publish the NEW final result, never the preceding State.
        if (fn_c) result_q <= round_i;
    end
endmodule

// Single-block primitive, internal helper for the minisoc_aes_top engine.
// No modes, RAM, PLL, SPI or system-level status semantics are implemented here.
//
// D-W08-MCP: each evaluation of the round datapath (initial AddRoundKey,
// nine rounds, final round) is a window of ROUND_CYCLES cycles. Everything
// that feeds the datapath (state_q, round_q and its round key, decrypt_q,
// initial_q, final_q) changes only on the edge that closes a window, and the
// result is captured only on that edge. Synthesis and STA therefore give the
// paths through datapath/state_o ROUND_CYCLES cycles (multicycle exception).
//
// D-CP-R9 (round 9 of the Week 8 correction plan): this module only
// connects small hierarchies (control, four state slices, round datapath,
// key expansion), so no wide register sits in a hierarchy with a large
// wire-load model, and every net between them leaves a flop and ends at
// one flop (the datapath and key step paths get their multicycles).
// Contract:
// - start_i and decrypt_i are sampled on edge k while idle (a start while
//   busy, the done edge included, is dropped); busy_o rises on edge k+1;
// - data_i is captured on edge k+3 and key_i on edge k+5 (key expansion
//   started on edge k+2): the caller holds them from edge k to edge k+5;
// - done_o pulses 10*KEY_CYCLES + 11*ROUND_CYCLES + 6 edges after k, with
//   data_o valid from then until the next result.
// D-CP-R12: rst_n holds four copies of the engine reset (the testbench ties
// them together): [0] control, [2:1] key expansion, [3] state slices, so
// no reset net from the engine drives more than four flops here.
module minisoc_aes_core #(
    parameter int ROUND_CYCLES = aes_transforms_pkg::AES_ROUND_CYCLES,
    parameter int KEY_CYCLES = aes_transforms_pkg::AES_KEY_CYCLES
) (
    input  logic         clk,
    input  logic [3:0]   rst_n,
    input  logic         start_i,
    input  logic         decrypt_i,
    input  logic [127:0] key_i,
    input  logic [127:0] data_i,
    output logic         busy_o,
    output logic         done_o,
    output logic [127:0] data_o
);
    logic [127:0] state_q, round_result, round_key;
    logic [3:0] round_q;
    logic decrypt_q, initial_q, final_q;
    logic key_start, keys_busy, keys_done, keys_valid;
    logic [3:0] load_s, commit_s, final_s;

    minisoc_aes_core_ctrl #(.ROUND_CYCLES(ROUND_CYCLES)) ctrl (
        .clk(clk), .rst_n(rst_n[0]), .start_i(start_i), .decrypt_i(decrypt_i),
        .keys_done_i(keys_done), .busy_o(busy_o), .done_o(done_o),
        .key_start_o(key_start), .round_o(round_q), .decrypt_o(decrypt_q),
        .initial_o(initial_q), .final_o(final_q),
        .load_o(load_s), .commit_o(commit_s), .final_s_o(final_s)
    );

    minisoc_aes_key_exp #(.KEY_CYCLES(KEY_CYCLES)) key_exp (
        .clk(clk), .rst_n(rst_n[2:1]), .start_i(key_start), .key_i(key_i),
        .round_i(round_q), .round_key_o(round_key),
        .busy_o(keys_busy), .done_o(keys_done), .valid_o(keys_valid)
    );

    // Instance and port names are used by the multicycle constraint
    // (engine/core/datapath/state_o): keep them in step with the Tcl.
    minisoc_aes_dp datapath (
        .state_i(state_q), .round_key_i(round_key), .decrypt_i(decrypt_q),
        .initial_round_i(initial_q), .final_round_i(final_q),
        .state_o(round_result)
    );

    // Instance names st0..st3 are used by the constraints and reports.
    minisoc_aes_state_slice st0 (
        .clk(clk), .rst_n(rst_n[3]), .load_i(load_s[0]), .commit_i(commit_s[0]),
        .final_i(final_s[0]), .data_i(data_i[31:0]), .round_i(round_result[31:0]),
        .state_o(state_q[31:0]), .result_o(data_o[31:0])
    );
    minisoc_aes_state_slice st1 (
        .clk(clk), .rst_n(rst_n[3]), .load_i(load_s[1]), .commit_i(commit_s[1]),
        .final_i(final_s[1]), .data_i(data_i[63:32]), .round_i(round_result[63:32]),
        .state_o(state_q[63:32]), .result_o(data_o[63:32])
    );
    minisoc_aes_state_slice st2 (
        .clk(clk), .rst_n(rst_n[3]), .load_i(load_s[2]), .commit_i(commit_s[2]),
        .final_i(final_s[2]), .data_i(data_i[95:64]), .round_i(round_result[95:64]),
        .state_o(state_q[95:64]), .result_o(data_o[95:64])
    );
    minisoc_aes_state_slice st3 (
        .clk(clk), .rst_n(rst_n[3]), .load_i(load_s[3]), .commit_i(commit_s[3]),
        .final_i(final_s[3]), .data_i(data_i[127:96]), .round_i(round_result[127:96]),
        .state_o(state_q[127:96]), .result_o(data_o[127:96])
    );

    // synopsys translate_off
    // D-W08-MCP check, in every simulation: no datapath input may change on
    // an edge inside an evaluation window (only the closing edge may).
    a_round_inputs_held: assert property (@(posedge clk) disable iff (!(&rst_n))
        ctrl.round_window && !ctrl.commit_any |=>
            $stable({state_q, round_key, round_q, decrypt_q, initial_q, final_q}))
        else $fatal(1, "MCP: AES round input changed inside its window");
    // The schedule is complete and readable before the first window.
    a_keys_ready: assert property (@(posedge clk) disable iff (!(&rst_n))
        ctrl.round_window |-> keys_valid && !keys_busy)
        else $fatal(1, "CORE: round window without a complete key schedule");
    // D-CP-R9: the slice copies equal the enables they replace.
    a_slice_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        {st3.ld_c, st2.ld_c, st1.ld_c, st0.ld_c} == {8{$past(ctrl.key_start_q)}} &&
        {st3.cm_c, st2.cm_c, st1.cm_c, st0.cm_c} == {8{ctrl.commit_any}} &&
        {st3.fn_c, st2.fn_c, st1.fn_c, st0.fn_c} == {4{ctrl.commit_final}})
        else $fatal(1, "CORE: a state slice copy differs from its enable");
    // D-CP-R12: the local hold copies equal the state they replace.
    a_hold_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        {st3.hold_q, st2.hold_q, st1.hold_q, st0.hold_q} === state_q)
        else $fatal(1, "CORE: a state hold copy differs from state_q");
    // synopsys translate_on
endmodule

`default_nettype wire
