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
    localparam int SW = (ROUND_CYCLES > 1) ? $clog2(ROUND_CYCLES) : 1;
    // D-CP1A: the commit look-ahead needs windows of three cycles or more.
    localparam bit LOOKAHEAD = ROUND_CYCLES >= 3;

    typedef enum logic [2:0] {IDLE, WAIT_KEYS, INIT_ARK, ROUND, FINAL_ROUND} phase_t;
    phase_t phase_q;
    logic [127:0] state_q, round_result, round_key;
    logic [3:0] round_q;
    logic [SW-1:0] stage_q;
    logic decrypt_q, initial_q, final_q, idle_q, stage_last_q;
    logic key_start, keys_busy, keys_done, keys_valid;
    logic [3:0] idle_s_q, commit_s_q, final_s_q;
    logic rst_q;

    // D-CP2: reset branch of the core control flops.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    wire keys_ready = keys_done && keys_valid && !keys_busy;
    wire stage_last = (ROUND_CYCLES >= 3) ? stage_last_q
                                          : (stage_q == SW'(ROUND_CYCLES - 1));
    // Window ends. With one cycle the initial AddRoundKey commits in the
    // WAIT_KEYS cycle, as in the original single-cycle core.
    wire commit_init = (ROUND_CYCLES == 1) ? (phase_q == WAIT_KEYS && keys_ready)
                                           : (initial_q && stage_last);
    wire commit_round = (ROUND_CYCLES == 1) ? (phase_q == ROUND)
                                            : (stage_last && !initial_q && !final_q);
    wire commit_final = (ROUND_CYCLES == 1) ? (phase_q == FINAL_ROUND)
                                            : (final_q && stage_last);
    // Next cycle closes a window (meaningful for ROUND_CYCLES >= 3).
    wire stage_next_last = (stage_q == SW'(ROUND_CYCLES - 2));
    // D-CP1A: slice enables.
    wire [3:0] load_s = idle_s_q & {4{start_i}};
    wire [3:0] commit_s = LOOKAHEAD ? commit_s_q
                                    : {4{commit_init || commit_round || commit_final}};
    wire [3:0] final_s = LOOKAHEAD ? final_s_q : {4{commit_final}};

    assign busy_o = !idle_q;
    assign key_start = start_i && idle_q;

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

    // Control flops: asynchronous reset from the core branch (D-CP2).
    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            phase_q <= IDLE;
            round_q <= 0;
            stage_q <= 0;
            decrypt_q <= 0;
            initial_q <= 0;
            final_q <= 0;
            done_o <= 0;
            idle_q <= 1;
            stage_last_q <= 0;
            idle_s_q <= '1;
            commit_s_q <= '0;
            final_s_q <= '0;
        end else begin
            done_o <= 0;
            stage_last_q <= stage_next_last;
            commit_s_q <= {4{stage_next_last}};
            final_s_q <= {4{final_q && stage_next_last}};
            case (phase_q)
                IDLE: if (start_i) begin
                    idle_q <= 0;
                    idle_s_q <= '0;
                    decrypt_q <= decrypt_i;
                    round_q <= decrypt_i ? 4'd10 : 4'd0;
                    initial_q <= 1'b1;
                    stage_q <= 0;
                    phase_q <= WAIT_KEYS;
                end
                WAIT_KEYS: if (keys_ready) begin
                    // This cycle opens the initial AddRoundKey window.
                    if (ROUND_CYCLES == 1) begin
                        round_q <= decrypt_q ? 4'd9 : 4'd1;
                        initial_q <= 1'b0;
                        phase_q <= ROUND;
                    end else begin
                        stage_q <= SW'(1);
                        phase_q <= INIT_ARK;
                    end
                end
                INIT_ARK: if (stage_last) begin
                    round_q <= decrypt_q ? 4'd9 : 4'd1;
                    initial_q <= 1'b0;
                    stage_q <= 0;
                    phase_q <= ROUND;
                end else stage_q <= stage_q + 1'b1;
                ROUND: if (stage_last) begin
                    round_q <= decrypt_q ? round_q - 1'b1 : round_q + 1'b1;
                    stage_q <= 0;
                    if ((!decrypt_q && round_q == 4'd9) ||
                        (decrypt_q && round_q == 4'd1)) begin
                        final_q <= 1'b1;
                        phase_q <= FINAL_ROUND;
                    end
                end else stage_q <= stage_q + 1'b1;
                FINAL_ROUND: if (stage_last) begin
                    done_o <= 1;
                    final_q <= 1'b0;
                    stage_q <= 0;
                    phase_q <= IDLE;
                    idle_q <= 1;
                    idle_s_q <= '1;
                end else stage_q <= stage_q + 1'b1;
                default: begin
                    phase_q <= IDLE;
                    idle_q <= 1;
                    idle_s_q <= '1;
                end
            endcase
        end
    end

    // Data flops: no reset. state_q is loaded on acceptance before any use;
    // data_o is meaningful only when done_o pulses (D-W08-RST).
    always_ff @(posedge clk) begin
        for (int s = 0; s < 4; s++) begin
            // Key expansion captures key_i on this same edge. A load while in
            // reset is harmless: the next acceptance reloads state_q.
            if (load_s[s]) state_q[32*s +: 32] <= data_i[32*s +: 32];
            else if (commit_s[s]) state_q[32*s +: 32] <= round_result[32*s +: 32];
            // Publish the NEW final result, never the preceding State.
            if (final_s[s]) data_o[32*s +: 32] <= round_result[32*s +: 32];
        end
    end

    // synopsys translate_off
    // D-W08-MCP check, in every simulation: no datapath input may change on
    // an edge inside an evaluation window (only the closing edge may).
    wire round_window = (ROUND_CYCLES > 1) &&
        ((phase_q == WAIT_KEYS && keys_ready) || phase_q == INIT_ARK ||
         phase_q == ROUND || phase_q == FINAL_ROUND);
    a_round_inputs_held: assert property (@(posedge clk) disable iff (!rst_n)
        round_window && !(commit_init || commit_round || commit_final) |=>
            $stable({state_q, round_key, round_q, decrypt_q, initial_q, final_q}))
        else $fatal(1, "MCP: AES round input changed inside its window");
    a_idle_copy: assert property (@(posedge clk) disable iff (!rst_n)
        idle_q == (phase_q == IDLE))
        else $fatal(1, "CORE: idle_q differs from phase_q");
    a_stage_last_copy: assert property (@(posedge clk) disable iff (!rst_n)
        stage_last == (stage_q == SW'(ROUND_CYCLES - 1)))
        else $fatal(1, "CORE: stage_last differs from stage_q");
    a_commit_select: assert property (@(posedge clk) disable iff (!rst_n)
        {commit_init, commit_round, commit_final} ==
        {(ROUND_CYCLES == 1) ? (phase_q == WAIT_KEYS && keys_ready)
                             : (phase_q == INIT_ARK && stage_last),
         phase_q == ROUND && stage_last, phase_q == FINAL_ROUND && stage_last})
        else $fatal(1, "CORE: commit selection differs from phase_q");
    // D-CP1A: every slice copy equals the enable it replaces.
    a_slice_copies: assert property (@(posedge clk) disable iff (!rst_n)
        idle_s_q == {4{idle_q}} &&
        (!LOOKAHEAD || (commit_s_q == {4{stage_last}} && final_s_q == {4{commit_final}})))
        else $fatal(1, "CORE: a slice enable copy differs from its enable");
    // synopsys translate_on
endmodule

`default_nettype wire
