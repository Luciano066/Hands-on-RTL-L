`timescale 1ns/1ps
`default_nettype none

// D27 functional clock model. Replace with clock-management technology for
// implementation, and validate its clock, reset and lock characteristics.
module minisoc_pll_mock #(
    parameter logic [15:0] LOCK_SEED = 16'hace1,
    parameter integer LOCK_MIN_CYCLES = 4
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       pll_enable_i,
    input  wire [1:0] pll_div_sel_i,
    output wire       sys_clk,
    output logic      locked_o
);
    localparam integer LOCK_FLOOR = (LOCK_MIN_CYCLES < 1) ? 1 : LOCK_MIN_CYCLES;
    localparam logic [15:0] RESET_SEED = (LOCK_SEED == 0) ? 16'h0001 : LOCK_SEED;
    logic acquiring_q;
    logic [15:0] lfsr_q;
    logic [31:0] wait_q;
    logic [1:0] divisor_q;

    // The waveform state has simulator power-up values and deliberately has
    // no async reset. An asserted reset cancels new pulses, while a pulse
    // already in progress ends on schedule when the reference keeps running.
    bit passthrough_open;
    bit divided_high;
    bit [2:0] half_count;
    wire run_requested = locked_o && pll_enable_i && pll_div_sel_i == divisor_q;
    wire [2:0] half_period = (divisor_q == 2'd3) ? 3'd4 :
                             (divisor_q == 2'd2) ? 3'd2 : 3'd1;

    // Falling-edge updates leave time for the always-on domain to sample
    // lock on the rising edge. Changing divisor invalidates an acquisition.
    always_ff @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            locked_o <= 0;
            acquiring_q <= 0;
            lfsr_q <= RESET_SEED;
            divisor_q <= 0;
            wait_q <= 0;
        end else if (!pll_enable_i ||
                     ((locked_o || acquiring_q) && pll_div_sel_i != divisor_q)) begin
            locked_o <= 0;
            acquiring_q <= 0;
        end else if (acquiring_q) begin
            if (wait_q == 1) begin
                locked_o <= 1;
                acquiring_q <= 0;
            end else wait_q <= wait_q - 1'b1;
        end else if (!locked_o && !divided_high) begin
            acquiring_q <= 1;
            divisor_q <= pll_div_sel_i;
            wait_q <= LOCK_FLOOR + {29'd0, lfsr_q[2:0]};
            lfsr_q <= {lfsr_q[14:0], lfsr_q[15] ^ lfsr_q[13] ^ lfsr_q[12] ^ lfsr_q[10]};
        end
    end

    // Bypass enable follows the request only while clk is low. Reset or a
    // disable in the high phase therefore cannot shorten the bypass pulse.
    always_latch begin
        if (!clk) passthrough_open = run_requested && divisor_q == 0;
    end

    // For /2, /4 and /8, a rising edge loads its own high-time count. The
    // count continues even if reset, disable or a new divisor removes lock.
    always_ff @(negedge clk) begin
        if (divided_high) begin
            if (half_count == 1) begin
                divided_high <= 0;
                half_count <= run_requested ? half_period : 3'd0;
            end else half_count <= half_count - 1'b1;
        end else if (!run_requested || divisor_q == 0) begin
            half_count <= 0;
        end else if (half_count > 1) begin
            half_count <= half_count - 1'b1;
        end else begin
            divided_high <= 1;
            half_count <= half_period;
        end
    end

    assign sys_clk = (clk && passthrough_open) || divided_high;
endmodule

`default_nettype wire
