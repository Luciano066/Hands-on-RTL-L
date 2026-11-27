`timescale 1ns/1ps
`default_nettype none

module minisoc_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_sclk,
    input  wire        spi_cs_n,
    input  wire        spi_mosi,
    output wire        spi_miso,
    input  wire        mem_clk,
    input  wire [31:0] mem_i_data,
    input  wire        mem_i_wr_en,
    input  wire [9:0]  mem_i_addr,
    output wire [31:0] mem_o_data
);
    wire ctrl_rst_n, sys_clk, pll_locked, transport_rst_n, engine_rst_n;
    wire pll_enable_request, owner_request;
    wire [1:0] pll_div_request;
    logic pll_enable_applied_q;
    logic [1:0] pll_div_applied_q;
    wire aes_parked, aes_granted;

    wire spi_cfg_valid, spi_cfg_ready, cdc_cfg_ready;
    wire [355:0] spi_cfg, engine_cfg;
    wire engine_cfg_valid, engine_cfg_ready;
    wire engine_status_valid, engine_status_ready, cdc_status_valid;
    wire [11:0] engine_status, cdc_status;
    logic operation_q;
    logic terminal_pending_q, terminal_ack_q, terminal_seen_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] terminal_ack_sync_q;

    wire aes_mem_en, aes_mem_we, ram_clk, ram_en, ram_we;
    wire [9:0] aes_mem_addr, ram_addr;
    wire [31:0] aes_mem_wdata, aes_mem_rdata, ram_wdata, ram_rdata;
    wire unused_overrun, unused_command_reject, unused_mem_granted;

    // Reset the transport at both ends from global reset only. Relock
    // reinitializes the idle engine, leaving the mailbox toggles intact.
    minisoc_reset_sync ctrl_reset (.clk(clk), .arst_n(rst_n), .rst_n(ctrl_rst_n));
    minisoc_reset_sync transport_reset (
        .clk(sys_clk), .arst_n(rst_n), .rst_n(transport_rst_n)
    );
    minisoc_reset_sync engine_reset (
        .clk(sys_clk), .arst_n(rst_n && pll_locked), .rst_n(engine_rst_n)
    );

    // A PLL change parks RAM on the external side before stopping sys_clk.
    // An accepted operation reserves both the clock and owner until the
    // terminal mailbox acknowledgement has returned to its source.
    wire pll_change = {pll_enable_request, pll_div_request} !=
                      {pll_enable_applied_q, pll_div_applied_q};
    wire select_aes = operation_q || (owner_request && pll_enable_applied_q &&
                                      pll_locked && !pll_change);
    wire can_dispatch = owner_request && aes_granted && pll_enable_applied_q &&
                        pll_locked && !pll_change;
    wire dispatch = spi_cfg_valid && !operation_q && can_dispatch;
    wire reject_start = spi_cfg_valid && !operation_q && !can_dispatch;
    assign spi_cfg_ready = !operation_q && (!can_dispatch || cdc_cfg_ready);

    always_ff @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            pll_enable_applied_q <= 1;
            pll_div_applied_q <= 0;
            operation_q <= 0;
            terminal_ack_sync_q <= 0;
            terminal_seen_q <= 0;
        end else begin
            terminal_ack_sync_q <= {terminal_ack_sync_q[0], terminal_ack_q};
            if (terminal_ack_sync_q[1] != terminal_seen_q) begin
                terminal_seen_q <= terminal_ack_sync_q[1];
                operation_q <= 0;
            end
            if (dispatch && cdc_cfg_ready) operation_q <= 1;

            if (!operation_q && aes_parked && pll_change) begin
                pll_enable_applied_q <= pll_enable_request;
                pll_div_applied_q <= pll_div_request;
            end
        end
    end

    // READY returns high only after the status mailbox observes the ACK
    // synchronized back from clk. A separate toggle reports that point.
    always_ff @(posedge sys_clk or negedge transport_rst_n) begin
        if (!transport_rst_n) begin
            terminal_pending_q <= 0;
            terminal_ack_q <= 0;
        end else if (terminal_pending_q && engine_status_ready) begin
            terminal_pending_q <= 0;
            terminal_ack_q <= ~terminal_ack_q;
        end else if (engine_status_valid && engine_status_ready && (|engine_status[2:1])) begin
            terminal_pending_q <= 1;
        end
    end

    // Diagnostics local to the peripheral are intentionally left off the public interface.
    minisoc_spi spi (
        .clk(clk), .rst_n(rst_n), .spi_sclk(spi_sclk), .spi_cs_n(spi_cs_n),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .cfg_valid_o(spi_cfg_valid), .cfg_ready_i(spi_cfg_ready), .cfg_o(spi_cfg),
        .status_valid_i(cdc_status_valid || reject_start),
        .status_i(cdc_status_valid ? cdc_status : 12'h004),
        .pll_locked_i(pll_locked), .mem_sel_aes_o(owner_request),
        .pll_enable_o(pll_enable_request), .pll_div_sel_o(pll_div_request),
        .overrun_o(unused_overrun), .command_reject_o(unused_command_reject)
    );

    minisoc_pll_mock pll (
        .clk(clk), .rst_n(rst_n), .pll_enable_i(pll_enable_applied_q),
        .pll_div_sel_i(pll_div_applied_q), .sys_clk(sys_clk), .locked_o(pll_locked)
    );

    minisoc_aes_cdc cdc (
        .clk(clk), .sys_clk(sys_clk), .rst_n(rst_n),
        .cfg_valid_i(dispatch), .cfg_ready_o(cdc_cfg_ready), .cfg_i(spi_cfg),
        .cfg_valid_o(engine_cfg_valid), .cfg_ready_i(engine_cfg_ready), .cfg_o(engine_cfg),
        .status_valid_i(engine_status_valid), .status_ready_o(engine_status_ready),
        .status_i(engine_status), .status_valid_o(cdc_status_valid), .status_ready_i(1'b1),
        .status_o(cdc_status)
    );

    minisoc_aes_top engine (
        .clk(sys_clk), .rst_n(engine_rst_n), .cfg_valid_i(engine_cfg_valid),
        .cfg_ready_o(engine_cfg_ready), .cfg_i(engine_cfg),
        .status_valid_o(engine_status_valid), .status_ready_i(engine_status_ready),
        .status_o(engine_status), .mem_en_o(aes_mem_en), .mem_wr_en_o(aes_mem_we),
        .mem_addr_o(aes_mem_addr), .mem_data_o(aes_mem_wdata), .mem_data_i(aes_mem_rdata)
    );

    minisoc_mem_owner owner (
        .clk(clk), .rst_n(rst_n), .mem_clk(mem_clk), .sys_clk(sys_clk),
        .select_aes_i(select_aes), .aes_granted_o(aes_granted), .aes_parked_o(aes_parked),
        .mem_granted_o(unused_mem_granted), .mem_addr_i(mem_i_addr), .mem_data_i(mem_i_data),
        .mem_wr_en_i(mem_i_wr_en), .mem_data_o(mem_o_data),
        .aes_addr_i(aes_mem_addr), .aes_data_i(aes_mem_wdata), .aes_en_i(aes_mem_en),
        .aes_wr_en_i(aes_mem_we), .aes_data_o(aes_mem_rdata),
        .ram_clk_o(ram_clk), .ram_en_o(ram_en), .ram_addr_o(ram_addr),
        .ram_data_o(ram_wdata), .ram_wr_en_o(ram_we), .ram_data_i(ram_rdata)
    );

    minisoc_memory ram (
        .clk(ram_clk), .en_i(ram_en), .wr_en_i(ram_we), .addr_i(ram_addr),
        .data_i(ram_wdata), .data_o(ram_rdata)
    );
endmodule
`default_nettype wire
