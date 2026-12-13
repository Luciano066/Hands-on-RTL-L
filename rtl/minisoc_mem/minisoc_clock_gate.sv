`timescale 1ns/1ps
`default_nettype none

// D-CP5 (P19): latch-based integrated clock gate. The enable is latched
// while clk_i is low and held while it is high, so gclk_o only ever passes
// whole high pulses of clk_i: no glitch and no truncated pulse, whenever
// en_i changes. This is the simulation model; synthesis and equivalence
// replace this file with syn/minisoc_clock_gate_icg.sv, which instances
// the library's integrated clock-gating cell with the same behavior.
module minisoc_clock_gate (
    input  wire clk_i,
    input  wire en_i,
    output wire gclk_o
);
    logic en_l;
    always_latch begin
        if (!clk_i) en_l <= en_i;
    end
    assign gclk_o = clk_i & en_l;
endmodule

`default_nettype wire
