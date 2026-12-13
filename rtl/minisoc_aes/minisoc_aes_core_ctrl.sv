`timescale 1ns/1ps
`default_nettype none

// Control of minisoc_aes_core: phase, round and stage counters, and the
// enables of the 128-bit state_q and data_o loads. The core keeps the data
// flops, the round datapath and the key expansion.
//
// D-CP-R2: a small hierarchy, so its nets get a small wire-load model
// (default_wire_load_mode "enclosed"), and a one-hot phase: each flag is the
// state, with no binary phase to decode in front of round_q or stage_q.
// The windows, commits and slice copies are the ones of D-W08-MCP,
// D-W08-GLUE and D-CP1A (see minisoc_aes_core); the reset branches follow
// D-CP2 with at most 12 flops each.
module minisoc_aes_core_ctrl #(
    parameter int ROUND_CYCLES = aes_transforms_pkg::AES_ROUND_CYCLES
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       start_i,
    input  logic       decrypt_i,
    input  logic       keys_ready_i,
    output logic       busy_o,
    output logic       done_o,
    output logic       key_start_o,
    output logic [3:0] round_o,
    output logic       decrypt_o,
    output logic       initial_o,
    output logic       final_o,
    // Load enables of state_q and data_o, one per 32-bit slice.
    // load_s_o is high on every IDLE cycle (D-CP-R3).
    output logic [7:0] load_s_o,
    output logic [3:0] commit_s_o,
    output logic [3:0] final_s_o
);
    localparam int SW = (ROUND_CYCLES > 1) ? $clog2(ROUND_CYCLES) : 1;
    // D-CP1A: the commit look-ahead needs windows of three cycles or more.
    localparam bit LOOKAHEAD = ROUND_CYCLES >= 3;

    // One-hot phase: IDLE, WAIT_KEYS, INIT_ARK, ROUND, FINAL_ROUND.
    logic st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q;
    logic [3:0] round_q;
    logic [SW-1:0] stage_q;
    logic decrypt_q, initial_q, final_q, done_q, stage_last_q;
    logic [3:0] commit_s_q, final_s_q;
    // D-CP-R6: the state_q load enable drives 16 flops per copy.
    logic [7:0] idle_s_q;

    // D-CP2: reset branches.
    logic rst_state_q, rst_round_q, rst_copy_q, rst_idle_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rst_state_q, rst_round_q, rst_copy_q, rst_idle_q} <= '0;
        else {rst_state_q, rst_round_q, rst_copy_q, rst_idle_q} <= '1;
    end

    wire stage_last = LOOKAHEAD ? stage_last_q : (stage_q == SW'(ROUND_CYCLES - 1));
    // Next cycle closes a window (meaningful for ROUND_CYCLES >= 3).
    wire stage_next_last = (stage_q == SW'(ROUND_CYCLES - 2));
    wire accept = st_idle_q && start_i;
    wire keys_go = st_keys_q && keys_ready_i;
    // Window ends. With one cycle the initial AddRoundKey commits in the
    // WAIT_KEYS cycle, as in the original single-cycle core.
    wire commit_init = (ROUND_CYCLES == 1) ? keys_go : (initial_q && stage_last);
    wire commit_round = (ROUND_CYCLES == 1) ? st_round_q : (stage_last && !initial_q && !final_q);
    wire commit_final = (ROUND_CYCLES == 1) ? st_final_q : (final_q && stage_last);
    wire init_end = (ROUND_CYCLES == 1) ? keys_go : (st_init_q && stage_last);
    wire round_end = st_round_q && stage_last;
    wire final_end = st_final_q && stage_last;
    wire last_round = decrypt_q ? (round_q == 4'd1) : (round_q == 4'd9);

    wire idle_d = (st_idle_q && !start_i) || final_end;
    wire keys_d = accept || (st_keys_q && !keys_ready_i);
    wire init_d = (ROUND_CYCLES > 1) && ((keys_go) || (st_init_q && !stage_last));
    wire round_d = init_end || (st_round_q && !(stage_last && last_round));
    wire final_d = (round_end && last_round) || (st_final_q && !stage_last);

    assign busy_o = !st_idle_q;
    assign done_o = done_q;
    assign key_start_o = start_i && st_idle_q;
    assign round_o = round_q;
    assign decrypt_o = decrypt_q;
    assign initial_o = initial_q;
    assign final_o = final_q;
    // D-CP1A: slice enables.
    // D-CP-R3: state_q tracks data_i on every IDLE cycle, so its load enable
    // does not wait for start_i. The acceptance edge is the last IDLE edge
    // and captures the accepted block; after it idle_s_q is low and state_q
    // holds. IDLE is outside every D-W08-MCP window.
    assign load_s_o = idle_s_q;
    assign commit_s_o = LOOKAHEAD ? commit_s_q : {4{commit_init || commit_round || commit_final}};
    assign final_s_o = LOOKAHEAD ? final_s_q : {4{commit_final}};

    always_ff @(posedge clk or negedge rst_state_q) begin
        if (!rst_state_q) begin
            {st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q} <= 5'b10000;
            decrypt_q <= 0;
            done_q <= 0;
            stage_last_q <= 0;
        end else begin
            {st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q} <=
                {idle_d, keys_d, init_d, round_d, final_d};
            if (accept) decrypt_q <= decrypt_i;
            done_q <= final_end;
            stage_last_q <= stage_next_last;
        end
    end

    // Round and stage counters and the datapath flags. Inside a window only
    // stage_q moves (D-W08-MCP).
    always_ff @(posedge clk or negedge rst_round_q) begin
        if (!rst_round_q) begin
            round_q <= 0;
            stage_q <= 0;
            initial_q <= 0;
            final_q <= 0;
        end else begin
            if (accept) begin
                round_q <= decrypt_i ? 4'd10 : 4'd0;
                initial_q <= 1'b1;
                stage_q <= 0;
            end else if (ROUND_CYCLES > 1 && keys_go) begin
                // This cycle opens the initial AddRoundKey window.
                stage_q <= SW'(1);
            end else if (st_init_q || st_round_q || st_final_q) begin
                stage_q <= stage_last ? SW'(0) : stage_q + 1'b1;
            end
            if (init_end) begin
                round_q <= decrypt_q ? 4'd9 : 4'd1;
                initial_q <= 1'b0;
            end
            if (round_end) begin
                round_q <= decrypt_q ? round_q - 1'b1 : round_q + 1'b1;
                if (last_round) final_q <= 1'b1;
            end
            if (final_end) final_q <= 1'b0;
        end
    end

    // D-CP1A: idle_s_q copies the IDLE flag; commit_s_q and final_s_q are
    // the window end (and the final commit) one cycle ahead.
    always_ff @(posedge clk or negedge rst_idle_q) begin
        if (!rst_idle_q) idle_s_q <= '1;
        else idle_s_q <= {8{idle_d}};
    end

    always_ff @(posedge clk or negedge rst_copy_q) begin
        if (!rst_copy_q) begin
            commit_s_q <= '0;
            final_s_q <= '0;
        end else begin
            commit_s_q <= {4{stage_next_last}};
            final_s_q <= {4{final_q && stage_next_last}};
        end
    end

    // synopsys translate_off
    // Used by the D-W08-MCP assertion in minisoc_aes_core.
    wire round_window = (ROUND_CYCLES > 1) &&
        (keys_go || st_init_q || st_round_q || st_final_q);
    wire commit_any = commit_init || commit_round || commit_final;
    a_phase_onehot: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot({st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q}))
        else $fatal(1, "CORE CTRL: phase is not one-hot");
    a_flags: assert property (@(posedge clk) disable iff (!rst_n)
        initial_q == (st_keys_q || st_init_q) && final_q == st_final_q)
        else $fatal(1, "CORE CTRL: initial_q/final_q differ from the phase");
    a_stage_last_copy: assert property (@(posedge clk) disable iff (!rst_n)
        stage_last == (stage_q == SW'(ROUND_CYCLES - 1)))
        else $fatal(1, "CORE CTRL: stage_last differs from stage_q");
    a_commit_select: assert property (@(posedge clk) disable iff (!rst_n)
        {commit_init, commit_round, commit_final} ==
        {(ROUND_CYCLES == 1) ? keys_go : (st_init_q && stage_last),
         st_round_q && stage_last, st_final_q && stage_last})
        else $fatal(1, "CORE CTRL: commit selection differs from the phase");
    // D-CP1A: every slice copy equals the enable it replaces.
    a_slice_copies: assert property (@(posedge clk) disable iff (!rst_n)
        idle_s_q == {8{st_idle_q}} &&
        (!LOOKAHEAD || (commit_s_q == {4{stage_last}} && final_s_q == {4{commit_final}})))
        else $fatal(1, "CORE CTRL: a slice enable copy differs from its enable");
    // synopsys translate_on
endmodule

`default_nettype wire
