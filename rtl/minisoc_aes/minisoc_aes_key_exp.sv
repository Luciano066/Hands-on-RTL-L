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

// D-CP-R9: control of the key schedule, alone in a small hierarchy so its
// nets get a small wire-load model (see minisoc_aes_key_exp). One-hot phase:
// - FREE: start_i is registered into start_q while FREE (its only load);
// - ACCEPT: start_q seen while FREE; loads the slice copies of the key load;
// - LOAD: the slices load key_i into bank entry 10 at its end, with rcon,
//   index and stage counter;
// - BUSY: the ten steps.
module minisoc_aes_key_ctrl #(
    parameter int KEY_CYCLES = aes_transforms_pkg::AES_KEY_CYCLES
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       start_i,
    // To the key slices, one copy each: key load (ACCEPT) and the step
    // look-ahead.
    output logic [3:0] load_o,
    output logic [3:0] step_o,
    output logic [7:0] rcon_o,
    output logic       busy_o,
    output logic       done_o,
    output logic       valid_o
);
    import aes_transforms_pkg::*;

    localparam int KW = $clog2(KEY_CYCLES);

    logic start_q, free_q, acc_q, ld_q, busy_q, done_q, valid_q;
    logic [3:0] load_q, step_q;
    logic [3:0] index_q;
    logic [KW-1:0] kstage_q;
    logic [7:0] rcon_q;
    // D-CP2: reset branches.
    logic rst_state_q, rst_count_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rst_state_q, rst_count_q} <= '0;
        else {rst_state_q, rst_count_q} <= '1;
    end

    wire accept = free_q && start_q;
    wire step_last = kstage_q == KW'(KEY_CYCLES - 1);
    wire last_end = busy_q && step_last && index_q == 4'd10;

    assign load_o = load_q;
    assign step_o = step_q;
    assign rcon_o = rcon_q;
    assign busy_o = !free_q;
    assign done_o = done_q;
    assign valid_o = valid_q;

    always_ff @(posedge clk or negedge rst_state_q) begin
        if (!rst_state_q) begin
            start_q <= 1'b0;
            free_q <= 1'b1;
            {acc_q, ld_q, busy_q, done_q, valid_q} <= '0;
            load_q <= '0;
        end else begin
            // start_i while not FREE (the last step included) is dropped.
            start_q <= start_i && free_q;
            free_q <= (free_q && !start_q) || last_end;
            acc_q <= accept;
            ld_q <= acc_q;
            busy_q <= ld_q || (busy_q && !last_end);
            done_q <= last_end;
            valid_q <= (valid_q && !accept) || last_end;
            load_q <= {4{accept}};
        end
    end

    // D-W08-MCP: each step is a window of KEY_CYCLES cycles. The current key
    // (bank entry 10) and rcon_q change only on the edge that closes a step,
    // and on the LOAD edge that opens the first one.
    always_ff @(posedge clk or negedge rst_count_q) begin
        if (!rst_count_q) begin
            index_q <= 4'd1;
            kstage_q <= '0;
            step_q <= '0;
        end else begin
            if (ld_q) begin
                index_q <= 4'd1;
                kstage_q <= '0;
            end else if (busy_q) begin
                if (!step_last) kstage_q <= kstage_q + 1'b1;
                else begin
                    kstage_q <= '0;
                    if (index_q != 4'd10) index_q <= index_q + 1'b1;
                end
            end
            // Three cycles before a step closes; each slice registers it
            // twice, so its local copies are high on the closing cycle.
            step_q <= {4{busy_q && kstage_q == KW'(KEY_CYCLES - 4)}};
        end
    end

    // Data flop: no reset (D-W08-RST); loaded on LOAD before any step.
    always_ff @(posedge clk) begin
        if (ld_q) rcon_q <= 8'h01;
        else if (busy_q && step_last && index_q != 4'd10) rcon_q <= xtime(rcon_q);
    end

    // synopsys translate_off
    initial if (KEY_CYCLES < 4) $fatal(1, "KEY CTRL: D-CP-R9 needs KEY_CYCLES >= 4");
    a_state_onehot: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot({free_q, acc_q, ld_q, busy_q}) && (start_q -> free_q || acc_q))
        else $fatal(1, "KEY CTRL: FREE/ACCEPT/LOAD/BUSY is not one-hot");
    a_lookahead: assert property (@(posedge clk) disable iff (!rst_n)
        load_q == {4{acc_q}} && step_q == {4{busy_q && kstage_q == KW'(KEY_CYCLES - 3)}})
        else $fatal(1, "KEY CTRL: a slice copy differs from the phase or stage");
    // synopsys translate_on
endmodule

// D-CP-R9: one 32-bit slice of the key bank (slice s = bits [32*s +: 32]).
// The bank is a shift register. LOAD puts key_i into entry 10 only; each
// step moves every entry down by one and loads the new key into entry 10,
// so after the ten steps entry r holds K(r), and entry 10 has always been
// the current key of the schedule. The load enables are local flops: ks_c
// copies the key load of the control, st_a/st_c the step look-ahead (two
// stages, so the control output drives one flop).
// D-CP-R10: st_c has one copy per entry (st_c[r] moves entry r, st_c[10]
// loads entry 10), so each copy drives 32 flops (it was 64).
module minisoc_aes_key_slice (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        load_i,
    input  logic        step_i,
    input  logic        valid_i,
    input  logic [3:0]  round_i,
    input  logic [31:0] key_i,
    input  logic [31:0] next_i,
    output logic [31:0] current_o,
    output logic [31:0] round_key_o
);
    logic [31:0] bank10_q;
    logic [31:0] bank_q [0:9];
    logic [31:0] entry;
    logic ks_c, st_a;
    logic [10:0] st_c;
    logic rst_q;

    // D-CP2: local reset branch.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 1'b0;
        else rst_q <= 1'b1;
    end

    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            ks_c <= 1'b0;
            st_a <= 1'b0;
            st_c <= '0;
        end else begin
            ks_c <= load_i;
            st_a <= step_i;
            st_c <= {11{st_a}};
        end
    end

    assign current_o = bank10_q;

    // Data flops: no reset (D-W08-RST). Nothing is readable before the
    // schedule is complete: round_key_o stays masked by valid_i.
    always_ff @(posedge clk) begin
        if (ks_c) bank10_q <= key_i;
        else if (st_c[10]) bank10_q <= next_i;
        for (int j = 0; j < 9; j++) begin
            if (st_c[j]) bank_q[j] <= bank_q[j + 1];
        end
        if (st_c[9]) bank_q[9] <= bank10_q;
    end

    // Indexed read for both directions; no alias for round_i > 10.
    always_comb begin
        entry = '0;
        for (int r = 0; r < 10; r++) begin
            if (round_i == 4'(r)) entry = bank_q[r];
        end
        if (round_i == 4'd10) entry = bank10_q;
        round_key_o = valid_i ? entry : '0;
    end
endmodule

// AES-128 schedule: K0 captured after acceptance, K1..K10 one per step.
// Indexed reads permit both forward and reverse traversal of unmodified keys.
//
// D-W08-MCP: each step is a window of KEY_CYCLES cycles (see the control).
//
// D-CP-R9 (round 9 of the Week 8 correction plan): the 2 GHz target (/1)
// failed on the paths that cross a large hierarchy, whose nets the library
// costs with a large wire-load model (default_wire_load_mode "enclosed").
// This module only connects small ones: the control, the step and four
// bank slices. Every net between them leaves a flop and ends at one flop,
// at most through one gate (the read path and the step get multicycles).
// Contract:
// - start_i is sampled on edge s while not busy; busy_o rises and valid_o
//   falls on edge s+1; start_i while busy has no effect;
// - key_i is captured on edge s+3: the caller holds it from s to s+3;
// - done_o pulses and valid_o rises on edge s+3+10*KEY_CYCLES.
// D-CP-R12: rst_n holds two copies of the engine reset (the testbench ties
// them together): [0] the control (two branches), ks0 and ks1; [1] ks2 and
// ks3. No reset net from the engine drives more than four flops here.
module minisoc_aes_key_exp #(
    parameter int KEY_CYCLES = aes_transforms_pkg::AES_KEY_CYCLES
) (
    input  logic         clk,
    input  logic [1:0]   rst_n,
    input  logic         start_i,
    input  logic [127:0] key_i,
    input  logic [3:0]   round_i,
    output logic [127:0] round_key_o,
    output logic         busy_o,
    output logic         done_o,
    output logic         valid_o
);
    logic [3:0] load, step;
    logic [7:0] rcon;
    logic [127:0] current, next_key;

    minisoc_aes_key_ctrl #(.KEY_CYCLES(KEY_CYCLES)) kctrl (
        .clk(clk), .rst_n(rst_n[0]), .start_i(start_i), .load_o(load), .step_o(step),
        .rcon_o(rcon), .busy_o(busy_o), .done_o(done_o), .valid_o(valid_o)
    );

    // Instance and port names are used by the multicycle constraint
    // (engine/core/key_exp/key_step/next_key_o): keep them in step.
    minisoc_aes_key_step key_step (
        .current_i(current), .rcon_i(rcon), .next_key_o(next_key)
    );

    // Instance names ks0..ks3 are used by the constraints and reports.
    minisoc_aes_key_slice ks0 (
        .clk(clk), .rst_n(rst_n[0]), .load_i(load[0]), .step_i(step[0]),
        .valid_i(valid_o), .round_i(round_i), .key_i(key_i[31:0]), .next_i(next_key[31:0]),
        .current_o(current[31:0]), .round_key_o(round_key_o[31:0])
    );
    minisoc_aes_key_slice ks1 (
        .clk(clk), .rst_n(rst_n[0]), .load_i(load[1]), .step_i(step[1]),
        .valid_i(valid_o), .round_i(round_i), .key_i(key_i[63:32]), .next_i(next_key[63:32]),
        .current_o(current[63:32]), .round_key_o(round_key_o[63:32])
    );
    minisoc_aes_key_slice ks2 (
        .clk(clk), .rst_n(rst_n[1]), .load_i(load[2]), .step_i(step[2]),
        .valid_i(valid_o), .round_i(round_i), .key_i(key_i[95:64]), .next_i(next_key[95:64]),
        .current_o(current[95:64]), .round_key_o(round_key_o[95:64])
    );
    minisoc_aes_key_slice ks3 (
        .clk(clk), .rst_n(rst_n[1]), .load_i(load[3]), .step_i(step[3]),
        .valid_i(valid_o), .round_i(round_i), .key_i(key_i[127:96]), .next_i(next_key[127:96]),
        .current_o(current[127:96]), .round_key_o(round_key_o[127:96])
    );

    // synopsys translate_off
    // D-W08-MCP check, in every simulation: the step inputs stay put until
    // the edge that closes the step.
    a_key_inputs_held: assert property (@(posedge clk) disable iff (!(&rst_n))
        kctrl.busy_q && !kctrl.step_last |=> $stable({current, rcon}))
        else $fatal(1, "MCP: key-schedule input changed inside its step");
    // D-CP-R9: every slice copy equals the enable it replaces.
    wire step_mid = kctrl.busy_q && int'(kctrl.kstage_q) == KEY_CYCLES - 2;
    a_slice_copies: assert property (@(posedge clk) disable iff (!(&rst_n))
        {ks3.ks_c, ks2.ks_c, ks1.ks_c, ks0.ks_c} == {4{kctrl.ld_q}} &&
        {ks3.st_a, ks2.st_a, ks1.st_a, ks0.st_a} == {4{step_mid}} &&
        {ks3.st_c, ks2.st_c, ks1.st_c, ks0.st_c} == {44{kctrl.busy_q && kctrl.step_last}})
        else $fatal(1, "KEY: a slice enable copy differs from its enable");
    // synopsys translate_on
endmodule

`default_nettype wire
