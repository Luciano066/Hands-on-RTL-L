`timescale 1ns/1ps
`default_nettype none

// D25 (P18): one synchronous port. Reads update the registered output;
// writes and idle cycles hold it. Neither array nor output has a reset.
module minisoc_memory (
    input  logic        clk,
    input  logic        en_i,
    input  logic        wr_en_i,
    input  logic [9:0]  addr_i,
    input  logic [31:0] data_i,
    output logic [31:0] data_o
);
    logic [31:0] words_q [0:1023];

    always_ff @(posedge clk) begin
        if (en_i) begin
            if (wr_en_i) words_q[addr_i] <= data_i;
            else data_o <= words_q[addr_i];
        end
    end
endmodule

`default_nettype wire
