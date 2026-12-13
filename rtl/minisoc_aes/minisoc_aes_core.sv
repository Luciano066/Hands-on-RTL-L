`timescale 1ns/1ps
`default_nettype none

// Single-block primitive, internal helper for the minisoc_aes_top engine.
// No modes, RAM, PLL, SPI or system-level status semantics are implemented here.
//
// D-W08-MCP: each evaluation of the round datapath (initial AddRoundKey,
// nine rounds, final round) is a window of ROUND_CYCLES cycles. Everything
// that feeds the datapath (state_q, round_q and its round key, decrypt_q,
// initial_q, final_q) changes only on the edge that closes a window, and the
// result is captured only on that edge. Synthesis and STA therefore give the
// paths through datapath/state_o ROUND_CYCLES cycles (multicycle exception).
// Latency = 10*KEY_CYCLES + 11*ROUND_CYCLES cycles (21 when both are 1).
//
// D-W08-GLUE: the load enables of state_q/data_o start at flops. idle_q
// copies (phase_q == IDLE) and, for ROUND_CYCLES >= 3, stage_last_q copies
// (stage_q == ROUND_CYCLES-1): stage_q is nonzero only inside a window, so
// it is loaded with (stage_q == ROUND_CYCLES-2). With ROUND_CYCLES > 1,
// stage_last is true only inside a window, initial_q marks INIT_ARK and
// final_q marks FINAL_ROUND, so they select the commit. Assertions below
// check every copy.
//
// Correction plan of the Week 8 report:
// D-CP1A: the 128-bit loads of state_q and data_o take their enables from
// flop copies per 32-bit slice (slice s = bits [32*s +: 32]): idle_s_q
// copies idle_q and gates start_i; for ROUND_CYCLES >= 3, commit_s_q
// copies stage_last_q (every window end commits) and final_s_q is
// commit_final one cycle ahead (final_q does not change inside a window).
// D-CP2: the control flops are reset from a local release flop, released
// one edge after rst_n rises; key_exp receives the raw rst_n and releases
// its own branch on the same edge.
// D-CP-R2: the control (one-hot phase, round and stage counters, flags and
// slice enables) lives in minisoc_aes_core_ctrl, a small hierarchy with its
// own wire-load model. This module keeps state_q, data_o, the datapath and
// the key expansion.
// D-CP-R3: state_q follows data_i on every IDLE cycle and keeps the value
// of the acceptance edge, so start_i is not in its load enable.
module minisoc_aes_core #(
    parameter int ROUND_CYCLES = aes_transforms_pkg::AES_ROUND_CYCLES,
    parameter int KEY_CYCLES = aes_transforms_pkg::AES_KEY_CYCLES
) (
    input  logic         clk,
    input  logic         rst_n,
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
    logic [3:0] commit_s, final_s;
    logic [7:0] load_s;

    wire keys_ready = keys_done && keys_valid && !keys_busy;

    minisoc_aes_core_ctrl #(.ROUND_CYCLES(ROUND_CYCLES)) ctrl (
        .clk(clk), .rst_n(rst_n), .start_i(start_i), .decrypt_i(decrypt_i),
        .keys_ready_i(keys_ready), .busy_o(busy_o), .done_o(done_o),
        .key_start_o(key_start), .round_o(round_q), .decrypt_o(decrypt_q),
        .initial_o(initial_q), .final_o(final_q),
        .load_s_o(load_s), .commit_s_o(commit_s), .final_s_o(final_s)
    );

    minisoc_aes_key_exp #(.KEY_CYCLES(KEY_CYCLES)) key_exp (
        .clk(clk), .rst_n(rst_n), .start_i(key_start), .key_i(key_i),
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

    // Data flops: no reset. state_q is loaded on acceptance before any use;
    // data_o is meaningful only when done_o pulses (D-W08-RST).
    always_ff @(posedge clk) begin
        // D-CP-R3: loaded on every IDLE cycle; the acceptance edge, where
        // key expansion captures key_i, is the last one. A load while in
        // reset is harmless: the next acceptance reloads state_q.
        // D-CP-R6: one load enable per 16 bits (h), commits per slice (h/2).
        for (int h = 0; h < 8; h++) begin
            if (load_s[h]) state_q[16*h +: 16] <= data_i[16*h +: 16];
            else if (commit_s[h/2]) state_q[16*h +: 16] <= round_result[16*h +: 16];
        end
        // Publish the NEW final result, never the preceding State.
        for (int s = 0; s < 4; s++) begin
            if (final_s[s]) data_o[32*s +: 32] <= round_result[32*s +: 32];
        end
    end

    // synopsys translate_off
    // D-W08-MCP check, in every simulation: no datapath input may change on
    // an edge inside an evaluation window (only the closing edge may).
    a_round_inputs_held: assert property (@(posedge clk) disable iff (!rst_n)
        ctrl.round_window && !ctrl.commit_any |=>
            $stable({state_q, round_key, round_q, decrypt_q, initial_q, final_q}))
        else $fatal(1, "MCP: AES round input changed inside its window");
    // synopsys translate_on
endmodule

`default_nettype wire
