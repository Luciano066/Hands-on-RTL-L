`timescale 1ns/1ps
`default_nettype none

// D-CP5: synthesis and equivalence view of rtl/minisoc_mem/minisoc_clock_gate.sv
// (selected in syn/minisoc_synopsys_common.tcl). It instances the SAED32
// latch-based integrated clock gate: GCLK = CLK & (latched EN | SE), with
// EN latched while CLK is low. The test enable is tied low.
module minisoc_clock_gate (
    input  wire clk_i,
    input  wire en_i,
    output wire gclk_o
);
    CGLPPSX2_RVT u_icg (.CLK(clk_i), .EN(en_i), .SE(1'b0), .GCLK(gclk_o));
endmodule

`default_nettype wire
