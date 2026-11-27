`timescale 1ns/1ps
`default_nettype none

// D26 (P19): functional clock handoff. Host quiesces external transactions
// before requesting AES ownership but continues mem_clk until handoff.
// A parked clock can stall a handoff. Clock cells and timing constraints
// still need selection and verification for the implementation technology.
module minisoc_mem_owner (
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
    typedef enum logic [2:0] {
        OPEN_MEM, OWN_MEM, CLOSE_MEM, OPEN_AES, OWN_AES, CLOSE_AES
    } owner_state_t;
    owner_state_t state_q;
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

    always_ff @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            state_q <= OPEN_MEM;
            mem_request_q <= 1'b1;
            aes_request_q <= 1'b0;
            mem_ack_sync_q <= '0;
            aes_ack_sync_q <= '0;
        end else begin
            mem_ack_sync_q <= {mem_ack_sync_q[0], mem_gate_q};
            aes_ack_sync_q <= {aes_ack_sync_q[0], aes_gate_q};
            case (state_q)
                OPEN_MEM: if (mem_ack_sync_q[1]) state_q <= OWN_MEM;
                OWN_MEM: if (select_aes_i) begin
                    mem_request_q <= 1'b0;
                    state_q <= CLOSE_MEM;
                end
                CLOSE_MEM: if (!mem_ack_sync_q[1]) begin
                    mem_request_q <= !select_aes_i;
                    aes_request_q <= select_aes_i;
                    if (select_aes_i) state_q <= OPEN_AES;
                    else state_q <= OPEN_MEM;
                end
                OPEN_AES: if (aes_ack_sync_q[1]) state_q <= OWN_AES;
                OWN_AES: if (!select_aes_i) begin
                    aes_request_q <= 1'b0;
                    state_q <= CLOSE_AES;
                end
                CLOSE_AES: if (!aes_ack_sync_q[1]) begin
                    mem_request_q <= !select_aes_i;
                    aes_request_q <= select_aes_i;
                    if (select_aes_i) state_q <= OPEN_AES;
                    else state_q <= OPEN_MEM;
                end
                default: begin
                    // Unknown/invalid owner state stays closed until reset.
                    mem_request_q <= 1'b0;
                    aes_request_q <= 1'b0;
                end
            endcase
        end
    end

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
    // and inhibits accesses. It makes no promise of finishing a RAM write.
    always_ff @(negedge mem_clk or negedge mem_rst_n) begin
        if (!mem_rst_n) mem_gate_q <= 1'b0;
        else mem_gate_q <= mem_req_sync_q[1];
    end

    always_ff @(negedge sys_clk or negedge aes_rst_n) begin
        if (!aes_rst_n) aes_gate_q <= 1'b0;
        else aes_gate_q <= aes_req_sync_q[1];
    end

    assign mem_granted_o = (state_q == OWN_MEM);
    assign aes_granted_o = (state_q == OWN_AES);
    assign aes_parked_o = (state_q == OPEN_MEM) || (state_q == OWN_MEM) ||
                         (state_q == CLOSE_MEM);

    assign ram_clk_o = (mem_clk & mem_gate_q) | (sys_clk & aes_gate_q);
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
