module owner_monitor (
    input wire rst_n, mem_granted_o, aes_granted_o, mem_gate_q, aes_gate_q,
    input wire ram_en_o
);
    always_comb begin
        if ($initstate) assume (!rst_n);
        assert (!(mem_granted_o && aes_granted_o));
        assert (!(mem_gate_q && aes_gate_q));
        if (!rst_n || (!mem_gate_q && !aes_gate_q))
            assert (!ram_en_o);
    end
endmodule

module owner_harness (
    input wire rst_n, clk, mem_clk, sys_clk, select_aes_i,
    input wire [9:0] mem_addr_i, aes_addr_i,
    input wire [31:0] mem_data_i, aes_data_i, ram_data_i,
    input wire mem_wr_en_i, aes_en_i, aes_wr_en_i
);
    wire mem_granted_o, aes_granted_o, mem_gate_q, aes_gate_q, ram_en_o;
    minisoc_mem_owner dut (
        .clk(clk), .rst_n(rst_n), .mem_clk(mem_clk), .sys_clk(sys_clk),
        .select_aes_i(select_aes_i), .aes_granted_o(aes_granted_o),
        .aes_parked_o(), .mem_granted_o(mem_granted_o),
        .mem_addr_i(mem_addr_i), .mem_data_i(mem_data_i),
        .mem_wr_en_i(mem_wr_en_i), .mem_data_o(),
        .aes_addr_i(aes_addr_i), .aes_data_i(aes_data_i), .aes_en_i(aes_en_i),
        .aes_wr_en_i(aes_wr_en_i), .aes_data_o(), .ram_clk_o(),
        .ram_en_o(ram_en_o), .ram_addr_o(), .ram_data_o(), .ram_wr_en_o(),
        .ram_data_i(ram_data_i), .mem_gate_q(mem_gate_q), .aes_gate_q(aes_gate_q)
    );
    owner_monitor monitor (.*);
endmodule

module mailbox_monitor #(
    parameter integer WIDTH = 32
) (
    input wire src_clk, src_rst_n, dst_clk, dst_rst_n,
    input wire src_valid_i, src_ready_o, dst_ready_i, dst_valid_o,
    input wire [WIDTH-1:0] hold_q,
    input wire req_q, ack_q
);
    reg src_past_valid = 0;
    reg dst_past_valid = 0;
    // The wrapper connects reset synchronizers to a common asynchronous reset.
    always @(posedge src_clk or negedge src_rst_n)
        if (!src_rst_n) src_past_valid <= 0;
        else src_past_valid <= 1;
    always @(posedge dst_clk or negedge dst_rst_n)
        if (!dst_rst_n) dst_past_valid <= 0;
        else dst_past_valid <= 1;

    always @(posedge src_clk)
        if (src_rst_n && src_past_valid && !$past(src_valid_i && src_ready_o)) begin
            assert ($stable(hold_q));
            assert ($stable(req_q));
        end

    always @(posedge dst_clk)
        if (dst_rst_n && dst_past_valid && $changed(ack_q))
            assert ($past(dst_valid_o && dst_ready_i));
endmodule

module mailbox_harness (
    input wire rst_n, src_clk, dst_clk, src_valid_i, dst_ready_i,
    input wire [355:0] src_data_i
);
    wire src_rst_n, dst_rst_n, src_ready_o, dst_valid_o, req_q, ack_q;
    wire [355:0] hold_q;
    always_comb if ($initstate) assume (!rst_n);
    minisoc_reset_sync src_reset (.clk(src_clk), .arst_n(rst_n), .rst_n(src_rst_n));
    minisoc_reset_sync dst_reset (.clk(dst_clk), .arst_n(rst_n), .rst_n(dst_rst_n));
    mailbox_356 box (
        .src_clk(src_clk), .src_rst_n(src_rst_n), .src_valid_i(src_valid_i),
        .src_data_i(src_data_i), .src_ready_o(src_ready_o), .dst_clk(dst_clk),
        .dst_rst_n(dst_rst_n), .dst_valid_o(dst_valid_o), .dst_data_o(),
        .dst_ready_i(dst_ready_i), .req_q(req_q), .ack_q(ack_q), .hold_q(hold_q)
    );
    mailbox_monitor #(.WIDTH(356)) monitor (.*);
endmodule
