`timescale 1ns/1ps
`default_nettype none

// D26 (P19): functional clock handoff. Host quiesces external transactions
// before requesting AES ownership but continues mem_clk until handoff.
// A parked clock can stall a handoff.
// D-CP5: each clock source reaches the RAM through a latch-based integrated
// clock gate (minisoc_clock_gate, the library ICG cell in synthesis), so
// the RAM clock only ever carries whole pulses of its source; the two gated
// clocks are ORed, and the handoff protocol never opens both gates.
// D-W08-GLUE: with SELECT_FLOP=1, select_aes_i is the D input of the
// controller's select flop and the owner registers its own copy of it, so
// the state machine starts from a local flop. The default keeps the direct
// select input of the unit testbench.
module minisoc_mem_owner #(
    parameter bit SELECT_FLOP = 1'b0
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        mem_clk,
    input  wire        sys_clk,
    input  wire        select_aes_i,
    output wire        aes_granted_o,
    output wire        aes_parked_o,
    output wire        mem_granted_o,

    input  wire [9:0]  mem_addr_i,
    input  wire [31:0] mem_data_i,
    input  wire        mem_wr_en_i,
    output wire [31:0] mem_data_o,

    input  wire [9:0]  aes_addr_i,
    input  wire [31:0] aes_data_i,
    input  wire        aes_en_i,
    input  wire        aes_wr_en_i,
    output wire [31:0] aes_data_o,

    output wire        ram_clk_o,
    output wire        ram_en_o,
    output wire [9:0]  ram_addr_o,
    output wire [31:0] ram_data_o,
    output wire        ram_wr_en_o,
    input  wire [31:0] ram_data_i
);
    // D-W08-OWNER: one-hot state, one flop per state, so every next-state
    // bit is a two-level function of flops (2 GHz clk). An all-zero state
    // (corruption) stays closed until reset: no term sets a state bit or a
    // request, which is the old behavior of the unused binary codes.
    logic open_mem_q, own_mem_q, close_mem_q, open_aes_q, own_aes_q, close_aes_q;
    wire ctrl_rst_n, mem_rst_n, aes_rst_n;
    logic mem_request_q, aes_request_q;
    logic mem_gate_q;
    // This gate qualifies the derived RAM clock and is observed through the
    // two-flop ACK synchronizer. Verilator flags both roles in full-top lint.
    /* verilator lint_off SYNCASYNCNET */
    logic aes_gate_q;
    /* verilator lint_on SYNCASYNCNET */
    (* ASYNC_REG = "TRUE" *) logic [1:0] mem_req_sync_q, aes_req_sync_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] mem_ack_sync_q, aes_ack_sync_q;

    minisoc_reset_sync ctrl_reset (.clk(clk), .arst_n(rst_n), .rst_n(ctrl_rst_n));
    minisoc_reset_sync mem_reset (.clk(mem_clk), .arst_n(rst_n), .rst_n(mem_rst_n));
    minisoc_reset_sync aes_reset (.clk(sys_clk), .arst_n(rst_n), .rst_n(aes_rst_n));

    logic select_q;
    generate
        if (SELECT_FLOP) begin : g_select_flop
            always_ff @(posedge clk or negedge ctrl_rst_n) begin
                if (!ctrl_rst_n) select_q <= 1'b0;
                else select_q <= select_aes_i;
            end
        end else begin : g_select_wire
            always_comb select_q = select_aes_i;
        end
    endgenerate

    wire mem_ack = mem_ack_sync_q[1];
    wire aes_ack = aes_ack_sync_q[1];
    // The closing side has seen its gate shut: hand over by select_q.
    wire hand_over = (close_mem_q && !mem_ack) || (close_aes_q && !aes_ack);
    always_ff @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            open_mem_q <= 1'b1;
            own_mem_q <= 1'b0;
            close_mem_q <= 1'b0;
            open_aes_q <= 1'b0;
            own_aes_q <= 1'b0;
            close_aes_q <= 1'b0;
            mem_request_q <= 1'b1;
            aes_request_q <= 1'b0;
            mem_ack_sync_q <= '0;
            aes_ack_sync_q <= '0;
        end else begin
            mem_ack_sync_q <= {mem_ack_sync_q[0], mem_gate_q};
            aes_ack_sync_q <= {aes_ack_sync_q[0], aes_gate_q};
            // OPEN_MEM -> OWN_MEM -> CLOSE_MEM -> OPEN_AES/OPEN_MEM, and the
            // same for AES: open until the gate ACK, own until select_q
            // changes, close until the ACK drops.
            open_mem_q  <= (open_mem_q && !mem_ack) || (hand_over && !select_q);
            own_mem_q   <= (open_mem_q && mem_ack) || (own_mem_q && !select_q);
            close_mem_q <= (own_mem_q && select_q) || (close_mem_q && mem_ack);
            open_aes_q  <= (open_aes_q && !aes_ack) || (hand_over && select_q);
            own_aes_q   <= (open_aes_q && aes_ack) || (own_aes_q && select_q);
            close_aes_q <= (own_aes_q && !select_q) || (close_aes_q && aes_ack);
            // Each request is set exactly in the OPEN and OWN states of its
            // side (next state), as before.
            mem_request_q <= open_mem_q || (own_mem_q && !select_q) || (hand_over && !select_q);
            aes_request_q <= open_aes_q || (own_aes_q && select_q) || (hand_over && select_q);
        end
    end

    // synopsys translate_off
    a_owner_onehot: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        $onehot({open_mem_q, own_mem_q, close_mem_q, open_aes_q, own_aes_q, close_aes_q}))
        else $fatal(1, "OWNER: state is not one-hot");
    a_owner_requests: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        mem_request_q == (open_mem_q || own_mem_q) &&
        aes_request_q == (open_aes_q || own_aes_q))
        else $fatal(1, "OWNER: requests differ from the state");
    // synopsys translate_on

    always_ff @(posedge mem_clk or negedge mem_rst_n) begin
        if (!mem_rst_n) mem_req_sync_q <= '0;
        else mem_req_sync_q <= {mem_req_sync_q[0], mem_request_q};
    end

    always_ff @(posedge sys_clk or negedge aes_rst_n) begin
        if (!aes_rst_n) aes_req_sync_q <= '0;
        else aes_req_sync_q <= {aes_req_sync_q[0], aes_request_q};
    end

    // Change a gate only while its clock goes low. The controller opens the
    // new gate after observing the old gate closed back in the clk domain.
    // Global reset is the exception: assertion closes both gates immediately
    // and inhibits accesses. It makes no promise of finishing a RAM write;
    // a RAM clock pulse already high still ends with its source (ICG latch).
    always_ff @(negedge mem_clk or negedge mem_rst_n) begin
        if (!mem_rst_n) mem_gate_q <= 1'b0;
        else mem_gate_q <= mem_req_sync_q[1];
    end

    always_ff @(negedge sys_clk or negedge aes_rst_n) begin
        if (!aes_rst_n) aes_gate_q <= 1'b0;
        else aes_gate_q <= aes_req_sync_q[1];
    end

    assign mem_granted_o = own_mem_q;
    assign aes_granted_o = own_aes_q;
    assign aes_parked_o = open_mem_q || own_mem_q || close_mem_q;

    wire mem_ram_clk, aes_ram_clk;
    minisoc_clock_gate mem_clock_gate (.clk_i(mem_clk), .en_i(mem_gate_q), .gclk_o(mem_ram_clk));
    minisoc_clock_gate aes_clock_gate (.clk_i(sys_clk), .en_i(aes_gate_q), .gclk_o(aes_ram_clk));
    assign ram_clk_o = mem_ram_clk | aes_ram_clk;
    // The data path follows the local gate. The control-domain grants are
    // acknowledgements and can lag opening or lead closing by several cycles.
    assign ram_en_o    = rst_n && (mem_gate_q || (aes_gate_q && aes_en_i));
    assign ram_wr_en_o = aes_gate_q ? aes_wr_en_i : mem_wr_en_i;
    assign ram_addr_o  = aes_gate_q ? aes_addr_i : mem_addr_i;
    assign ram_data_o  = aes_gate_q ? aes_data_i : mem_data_i;
    assign mem_data_o  = mem_gate_q ? ram_data_i : 32'b0;
    assign aes_data_o  = aes_gate_q ? ram_data_i : 32'b0;
endmodule

`default_nettype wire
