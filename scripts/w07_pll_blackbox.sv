// Synthesis boundary for the behavioral PLL. No timing or functional model.
(* blackbox *) module minisoc_pll_mock (
    input wire clk, input wire rst_n, input wire pll_enable_i,
    input wire [1:0] pll_div_sel_i,
    output wire sys_clk, output wire locked_o
);
endmodule
