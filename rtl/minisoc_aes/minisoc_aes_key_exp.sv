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

    logic [127:0] keys_q [0:10];
    logic [127:0] current_q, next_key;
    logic [3:0] index_q;
    logic [7:0] rcon_q;
    logic [KW-1:0] kstage_q;

    wire step_last = (kstage_q == KW'(KEY_CYCLES - 1));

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
        if (busy_o) begin
            if (step_last) begin
                keys_q[index_q] <= next_key;
                current_q <= next_key;
            end
        end else if (start_i) begin
            keys_q[0] <= key_i;
            current_q <= key_i;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            index_q <= 1;
            rcon_q <= 8'h01;
            kstage_q <= 0;
            busy_o <= 0;
            done_o <= 0;
            valid_o <= 0;
        end else begin
            done_o <= 0;
            if (busy_o) begin
                // start_i while busy has no effect, including the last edge.
                if (!step_last) kstage_q <= kstage_q + 1'b1;
                else begin
                    kstage_q <= 0;
                    if (index_q == 4'd10) begin
                        busy_o <= 0;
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
    // synopsys translate_on
endmodule

`default_nettype wire
