module w07_round_gold (
    input wire [127:0] state_i,
    input wire [127:0] round_key_i,
    input wire decrypt_i,
    input wire [1:0] phase_i,
    output wire [127:0] state_o
);
    // Encoding and decode from minisoc_aes_core: IDLE=0, WAIT_KEYS=1,
    // ROUND=2, FINAL_ROUND=3. state_i and round_key_i remain independent.
    minisoc_aes_dp round_dp (
        .state_i(state_i), .round_key_i(round_key_i), .decrypt_i(decrypt_i),
        .initial_round_i(phase_i == 2'd1), .final_round_i(phase_i == 2'd3),
        .state_o(state_o)
    );
endmodule
