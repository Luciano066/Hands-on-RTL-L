`timescale 1ns/1ps
`default_nettype none

// One AES-128 key-schedule step (pure combinational). A separate module so
// its output pins (key_step/next_key_o) anchor the multicycle constraint.
module minisoc_aes_key_step (
    input  logic [127:0] current_i,
    input  logic [7:0]   rcon_i,
    output logic [127:0] next_key_o
);
    import aes_transforms_pkg::*;

    logic [31:0] substituted, w0, w1, w2, w3;

    // RotWord of the final word, SubWord, then the round constant.
    assign substituted = {aes_sbox(current_i[23:16]), aes_sbox(current_i[15:8]),
                          aes_sbox(current_i[7:0]), aes_sbox(current_i[31:24])};
    assign w0 = current_i[127:96] ^ substituted ^ {rcon_i, 24'h0};
    assign w1 = current_i[95:64] ^ w0;
    assign w2 = current_i[63:32] ^ w1;
    assign w3 = current_i[31:0] ^ w2;
    assign next_key_o = {w0, w1, w2, w3};
endmodule

// AES-128 schedule: K0 captured at acceptance, K1..K10 one per step.
// Indexed reads permit both forward and reverse traversal of unmodified keys.
//
// D-W08-MCP: each step is a window of KEY_CYCLES cycles. current_q and
// rcon_q change only on the edge that closes a step, which is also the only
// edge that captures next_key. Latency = 10*KEY_CYCLES cycles.
//
// Correction plan of the Week 8 report:
// D-CP1A: the 128-bit loads of the key bank and current_q take their
// enables from flop copies per 32-bit slice (slice s = bits [32*s +: 32]):
// free_s_q copies !busy_o and gates start_i; for KEY_CYCLES >= 3, step_s_q
// is (busy_o && step_last) one cycle ahead.
// D-CP2: the control flops are reset from a local release flop, released
// one edge after rst_n rises.
module minisoc_aes_key_exp #(
    parameter int KEY_CYCLES = aes_transforms_pkg::AES_KEY_CYCLES
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         start_i,
    input  logic [127:0] key_i,
    input  logic [3:0]   round_i,
    output logic [127:0] round_key_o,
    output logic         busy_o,
    output logic         done_o,
    output logic         valid_o
);
    import aes_transforms_pkg::*;

    localparam int KW = (KEY_CYCLES > 1) ? $clog2(KEY_CYCLES) : 1;
    // D-CP1A: the step look-ahead needs steps of three cycles or more.
    localparam bit LOOKAHEAD = KEY_CYCLES >= 3;

    logic [127:0] keys_q [0:10];
    logic [127:0] current_q, next_key;
    logic [3:0] index_q;
    logic [7:0] rcon_q;
    logic [KW-1:0] kstage_q;
    logic [3:0] free_s_q, step_s_q;
    logic rst_q;

    // D-CP2: reset branch of the key schedule control flops.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    wire step_last = (kstage_q == KW'(KEY_CYCLES - 1));
    // Next cycle closes a step (meaningful for KEY_CYCLES >= 3).
    wire step_next_last = busy_o && (kstage_q == KW'(KEY_CYCLES - 2));
    // D-CP1A: slice enables. A start is taken only while not busy.
    wire [3:0] start_s = free_s_q & {4{start_i}};
    wire [3:0] step_s = LOOKAHEAD ? step_s_q : {4{busy_o && step_last}};

    // Instance and port names are used by the multicycle constraint
    // (engine/core/key_exp/key_step/next_key_o): keep them in step.
    minisoc_aes_key_step key_step (
        .current_i(current_q), .rcon_i(rcon_q), .next_key_o(next_key)
    );

    // Unreset bank is inaccessible until all eleven keys have been written.
    // This is validity masking, not a claim of physical key zeroization.
    assign round_key_o = (valid_o && round_i <= 4'd10) ? keys_q[round_i] : 128'h0;

    // Data flops: no reset (D-W08-RST). Loaded on acceptance before use;
    // round_key_o stays masked by valid_o, which is reset.
    always_ff @(posedge clk) begin
        for (int s = 0; s < 4; s++) begin
            if (step_s[s]) begin
                keys_q[index_q][32*s +: 32] <= next_key[32*s +: 32];
                current_q[32*s +: 32] <= next_key[32*s +: 32];
            end else if (start_s[s]) begin
                keys_q[0][32*s +: 32] <= key_i[32*s +: 32];
                current_q[32*s +: 32] <= key_i[32*s +: 32];
            end
        end
    end

    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            index_q <= 1;
            rcon_q <= 8'h01;
            kstage_q <= 0;
            busy_o <= 0;
            done_o <= 0;
            valid_o <= 0;
            free_s_q <= '1;
            step_s_q <= '0;
        end else begin
            done_o <= 0;
            step_s_q <= {4{step_next_last}};
            if (busy_o) begin
                // start_i while busy has no effect, including the last edge.
                if (!step_last) kstage_q <= kstage_q + 1'b1;
                else begin
                    kstage_q <= 0;
                    if (index_q == 4'd10) begin
                        busy_o <= 0;
                        free_s_q <= '1;
                        done_o <= 1;
                        valid_o <= 1;
                    end else begin
                        index_q <= index_q + 1'b1;
                        rcon_q <= xtime(rcon_q);
                    end
                end
            end else if (start_i) begin
                index_q <= 1;
                rcon_q <= 8'h01;
                kstage_q <= 0;
                busy_o <= 1;
                free_s_q <= '0;
                valid_o <= 0;
            end
        end
    end

    // synopsys translate_off
    // D-W08-MCP check, in every simulation: the step inputs stay put until
    // the edge that closes the step.
    a_key_inputs_held: assert property (@(posedge clk) disable iff (!rst_n)
        (KEY_CYCLES > 1) && busy_o && !step_last |=> $stable({current_q, rcon_q}))
        else $fatal(1, "MCP: key-schedule input changed inside its step");
    // D-CP1A: every slice copy equals the enable it replaces.
    a_slice_copies: assert property (@(posedge clk) disable iff (!rst_n)
        free_s_q == {4{!busy_o}} &&
        (!LOOKAHEAD || step_s_q == {4{busy_o && step_last}}))
        else $fatal(1, "KEY: a slice enable copy differs from its enable");
    // synopsys translate_on
endmodule

`default_nettype wire
