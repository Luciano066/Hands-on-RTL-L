`timescale 1ns/1ps
`default_nettype none

// Control of minisoc_aes_core: phase, round and stage counters, and the
// look-ahead flops that the state slices register into their own enables.
// The core keeps only connections: the state slices, the round datapath and
// the key expansion are separate hierarchies.
//
// D-CP-R2: a small hierarchy, so its nets get a small wire-load model
// (default_wire_load_mode "enclosed"), and a one-hot phase: each flag is the
// state, with no binary phase to decode in front of round_q or stage_q.
// The windows follow D-W08-MCP; the reset branches follow D-CP2 with at most
// 12 flops each.
//
// D-CP-R9: every input that crosses the core is registered before use, by
// one flop: start_i into start_q (while IDLE, so a start while busy is
// dropped), decrypt_i into dec_in_q and keys_done_i into keys_done_q. The
// acceptance (IDLE and start_q) loads the round counter and flags, the key
// expansion start and the slice loads. The slices take their enables from
// flops of this block, registered once more inside each slice:
// - load_o: acceptance, so state_q loads data_i three edges after the
//   start_i sample;
// - commit_o: the window end two cycles ahead (stage_q == ROUND_CYCLES-3);
// - final_s_o: the same for the final window.
module minisoc_aes_core_ctrl #(
    parameter int ROUND_CYCLES = aes_transforms_pkg::AES_ROUND_CYCLES
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       start_i,
    input  logic       decrypt_i,
    input  logic       keys_done_i,
    output logic       busy_o,
    output logic       done_o,
    output logic       key_start_o,
    output logic [3:0] round_o,
    output logic       decrypt_o,
    output logic       initial_o,
    output logic       final_o,
    // One copy per 32-bit state slice.
    output logic [3:0] load_o,
    output logic [3:0] commit_o,
    output logic [3:0] final_s_o
);
    localparam int SW = $clog2(ROUND_CYCLES);

    // One-hot phase: IDLE, WAIT_KEYS, INIT_ARK, ROUND, FINAL_ROUND.
    logic st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q;
    logic [3:0] round_q;
    logic [SW-1:0] stage_q;
    logic start_q, dec_in_q, keys_done_q;
    logic decrypt_q, initial_q, final_q, done_q, stage_last_q;
    logic key_start_q;
    logic [3:0] load_q, commit_q, final_s_q;

    // D-CP2: reset branches.
    logic rst_state_q, rst_round_q, rst_copy_q, rst_win_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rst_state_q, rst_round_q, rst_copy_q, rst_win_q} <= '0;
        else {rst_state_q, rst_round_q, rst_copy_q, rst_win_q} <= '1;
    end

    wire accept = st_idle_q && start_q;
    // stage_last_q copies (stage_q == ROUND_CYCLES-1): stage_q is nonzero
    // only inside a window, so it is loaded with (stage_q == ROUND_CYCLES-2).
    wire stage_last = stage_last_q;
    wire stage_next_last = stage_q == SW'(ROUND_CYCLES - 2);
    wire stage_ahead = stage_q == SW'(ROUND_CYCLES - 3);
    wire keys_go = st_keys_q && keys_done_q;
    wire init_end = st_init_q && stage_last;
    wire round_end = st_round_q && stage_last;
    wire final_end = st_final_q && stage_last;
    wire last_round = decrypt_q ? (round_q == 4'd1) : (round_q == 4'd9);

    wire idle_d = (st_idle_q && !start_q) || final_end;
    wire keys_d = accept || (st_keys_q && !keys_done_q);
    // The keys_go cycle opens the initial AddRoundKey window.
    wire init_d = keys_go || (st_init_q && !stage_last);
    wire round_d = init_end || (st_round_q && !(stage_last && last_round));
    wire final_d = (round_end && last_round) || (st_final_q && !stage_last);

    assign busy_o = !st_idle_q;
    assign done_o = done_q;
    assign key_start_o = key_start_q;
    assign round_o = round_q;
    assign decrypt_o = decrypt_q;
    assign initial_o = initial_q;
    assign final_o = final_q;
    assign load_o = load_q;
    assign commit_o = commit_q;
    assign final_s_o = final_s_q;

    always_ff @(posedge clk or negedge rst_state_q) begin
        if (!rst_state_q) begin
            {st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q} <= 5'b10000;
            start_q <= 0;
            decrypt_q <= 0;
            done_q <= 0;
            stage_last_q <= 0;
            keys_done_q <= 0;
        end else begin
            {st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q} <=
                {idle_d, keys_d, init_d, round_d, final_d};
            // start_i while busy (the done edge included) is dropped.
            start_q <= start_i && st_idle_q;
            if (accept) decrypt_q <= dec_in_q;
            done_q <= final_end;
            stage_last_q <= stage_next_last;
            keys_done_q <= keys_done_i;
        end
    end

    // Data flop: no reset (D-W08-RST). decrypt_i is sampled with start_i and
    // used on the acceptance edge.
    always_ff @(posedge clk) dec_in_q <= decrypt_i;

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
                round_q <= dec_in_q ? 4'd10 : 4'd0;
                initial_q <= 1'b1;
                stage_q <= 0;
            end else if (keys_go) begin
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

    // D-CP-R9: acceptance copies (key expansion start and state loads).
    always_ff @(posedge clk or negedge rst_copy_q) begin
        if (!rst_copy_q) begin
            key_start_q <= 0;
            load_q <= '0;
        end else begin
            key_start_q <= accept;
            load_q <= {4{accept}};
        end
    end

    // D-CP-R9: window ends two cycles ahead. stage_q equals ROUND_CYCLES-3
    // only inside a window (it is 0 everywhere else), and final_q does not
    // change inside one.
    always_ff @(posedge clk or negedge rst_win_q) begin
        if (!rst_win_q) begin
            commit_q <= '0;
            final_s_q <= '0;
        end else begin
            commit_q <= {4{stage_ahead}};
            final_s_q <= {4{final_q && stage_ahead}};
        end
    end

    // synopsys translate_off
    initial if (ROUND_CYCLES < 4) $fatal(1, "CORE CTRL: D-CP-R9 needs ROUND_CYCLES >= 4");
    // Used by the assertions in minisoc_aes_core.
    wire round_window = keys_go || st_init_q || st_round_q || st_final_q;
    wire commit_any = (st_init_q || st_round_q || st_final_q) && stage_last;
    wire commit_final = final_q && stage_last;
    a_phase_onehot: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot({st_idle_q, st_keys_q, st_init_q, st_round_q, st_final_q}))
        else $fatal(1, "CORE CTRL: phase is not one-hot");
    a_flags: assert property (@(posedge clk) disable iff (!rst_n)
        initial_q == (st_keys_q || st_init_q) && final_q == st_final_q)
        else $fatal(1, "CORE CTRL: initial_q/final_q differ from the phase");
    a_stage_last_copy: assert property (@(posedge clk) disable iff (!rst_n)
        stage_last == (stage_q == SW'(ROUND_CYCLES - 1)))
        else $fatal(1, "CORE CTRL: stage_last differs from stage_q");
    a_accept_copies: assert property (@(posedge clk) disable iff (!rst_n)
        load_q == {4{key_start_q}} && (key_start_q -> st_keys_q && initial_q))
        else $fatal(1, "CORE CTRL: an acceptance copy differs from the phase");
    a_window_lookahead: assert property (@(posedge clk) disable iff (!rst_n)
        commit_q == {4{stage_next_last}} && final_s_q == {4{final_q && stage_next_last}})
        else $fatal(1, "CORE CTRL: a window look-ahead differs from stage_q");
    // synopsys translate_on
endmodule

`default_nettype wire
