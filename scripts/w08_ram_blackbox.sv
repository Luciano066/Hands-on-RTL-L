// W08 equivalence boundary for the RAM: DC reads minisoc_memory as interface
// only (SRAM macro slot), so Formality compares both sides against this box.
(* blackbox *) module minisoc_memory (
    input wire clk, input wire en_i, input wire wr_en_i,
    input wire [9:0] addr_i, input wire [31:0] data_i,
    output wire [31:0] data_o
);
endmodule
