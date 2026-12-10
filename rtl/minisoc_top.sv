`timescale 1ns/1ps
`default_nettype none

// D-W08-GLUE: the decisions of the clk domain (PLL request/apply, owner
// select, START dispatch/reject, status to the SPI bank, terminal ACK) and
// the sys_clk terminal handshake live in this small block, not in the top.
// With a wire-load model every net of the top is costed for the area of the
// whole chip (about 0.15 ns per net), while a small block keeps its nets
// short; the top is left as wiring only (no top-level glue logic).
//
// Every signal taken from another block is registered on entry and every
// decision sent out is a flop, so a clk path crosses at most one block
// boundary. select_aes_d_o is the exception: it is the D input of
// select_aes_q, and the owner keeps its own copy of that flop
// (SELECT_FLOP), so both copies hold the same value on every cycle.
// The registered views are one cycle old. They are safe because:
//   - only this block writes the config mailbox, so a mailbox seen empty
//     stays empty until our own offer; send (cdc_cfg_valid_o) is a single
//     cycle offer that the mailbox always accepts on the next edge;
//   - the owner state follows select_aes_q. granted_q/parked_q are one
//     cycle old, so dispatch and PLL apply also require select_aes_q to be
//     unchanged on the last two cycles, which fixes the owner state of the
//     current and of the next cycle;
//   - SPI frames are >= 1.6 us apart, so a START never meets a
//     SYSTEM_CONTROL write inside these few cycles (as in D-W08-CLK).
// Completion status reaches the SPI bank one clk cycle later than before;
// a reject is sent on the same edge as the SPI ready pulse, as before.
module minisoc_ctrl (
    input  wire        clk,
    input  wire        ctrl_rst_n,
    input  wire        sys_clk,
    input  wire        transport_rst_n,
    input  wire        spi_cfg_valid_i,
    output logic       spi_cfg_ready_o,
    output logic       spi_status_valid_o,
    output logic [11:0] spi_status_o,
    input  wire        owner_request_i,
    input  wire        pll_enable_request_i,
    input  wire [1:0]  pll_div_request_i,
    input  wire        pll_locked_i,
    output logic       pll_enable_o,
    output logic [1:0] pll_div_o,
    output logic       cdc_cfg_valid_o,
    input  wire        cdc_cfg_ready_i,
    input  wire        cdc_status_valid_i,
    input  wire [11:0] cdc_status_i,
    input  wire        engine_status_valid_i,
    input  wire        engine_status_ready_i,
    input  wire [11:0] engine_status_i,
    output wire        select_aes_d_o,
    input  wire        aes_granted_i,
    input  wire        aes_parked_i
);
    logic cfg_valid_q, box_empty_q, owner_req_q, granted_q, parked_q;
    logic [2:0] pll_req_q; // {div, enable}
    logic operation_q, pll_change_q, select_aes_q, select_d1_q;
    logic owner_term_q, can_dispatch_q, cfg_ack_d1_q;
    logic terminal_pending_q, terminal_ack_q, terminal_seen_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] terminal_ack_sync_q;

    wire terminal_seen = terminal_ack_sync_q[1] != terminal_seen_q;
    // The SPI request stays visible for two cycles after our ready pulse.
    wire start_seen = cfg_valid_q && !operation_q && !spi_cfg_ready_o && !cfg_ack_d1_q;
    wire start_run = start_seen && can_dispatch_q && box_empty_q;
    wire start_reject = start_seen && !can_dispatch_q;
    wire operation_d = start_run || (operation_q && !terminal_seen);
    wire owner_ok = owner_term_q && !pll_change_q;
    assign select_aes_d_o = operation_d || owner_ok;

    always_ff @(posedge clk or negedge ctrl_rst_n) begin
        if (!ctrl_rst_n) begin
            cfg_valid_q <= 0; box_empty_q <= 0; owner_req_q <= 0;
            pll_req_q <= 3'b001; // SYSTEM_CONTROL reset: PLL enabled, /1.
            granted_q <= 0; parked_q <= 0;
            pll_enable_o <= 1; pll_div_o <= 0;
            operation_q <= 0; pll_change_q <= 0;
            select_aes_q <= 0; select_d1_q <= 0;
            owner_term_q <= 0; can_dispatch_q <= 0;
            spi_cfg_ready_o <= 0; cfg_ack_d1_q <= 0; cdc_cfg_valid_o <= 0;
            spi_status_valid_o <= 0;
            terminal_ack_sync_q <= 0; terminal_seen_q <= 0;
        end else begin
            // Entry registers.
            cfg_valid_q <= spi_cfg_valid_i;
            box_empty_q <= cdc_cfg_ready_i;
            owner_req_q <= owner_request_i;
            pll_req_q <= {pll_div_request_i, pll_enable_request_i};
            granted_q <= aes_granted_i;
            parked_q <= aes_parked_i;
            terminal_ack_sync_q <= {terminal_ack_sync_q[0], terminal_ack_q};
            if (terminal_seen) terminal_seen_q <= terminal_ack_sync_q[1];

            pll_change_q <= pll_req_q != {pll_div_o, pll_enable_o};
            owner_term_q <= owner_req_q && pll_enable_o && pll_locked_i && !pll_change_q;
            operation_q <= operation_d;
            select_aes_q <= select_aes_d_o;
            select_d1_q <= select_aes_q;
            can_dispatch_q <= owner_ok && granted_q && select_aes_q && select_d1_q;

            // START: one ready pulse to the SPI bank, and either one offer to
            // the config mailbox or an ERROR status.
            spi_cfg_ready_o <= start_run || start_reject;
            cfg_ack_d1_q <= spi_cfg_ready_o;
            cdc_cfg_valid_o <= start_run;
            spi_status_valid_o <= cdc_status_valid_i || start_reject;

            if (!operation_q && parked_q && pll_change_q && !select_aes_q && !select_d1_q) begin
                pll_enable_o <= pll_req_q[0];
                pll_div_o <= pll_req_q[2:1];
            end
        end
    end
    // Data flop: no reset, read only under spi_status_valid_o (D-W08-RST).
    always_ff @(posedge clk) spi_status_o <= cdc_status_valid_i ? cdc_status_i : 12'h004;

    // READY returns high only after the status mailbox observes the ACK
    // synchronized back from clk. A separate toggle reports that point.
    always_ff @(posedge sys_clk or negedge transport_rst_n) begin
        if (!transport_rst_n) begin
            terminal_pending_q <= 0;
            terminal_ack_q <= 0;
        end else if (terminal_pending_q && engine_status_ready_i) begin
            terminal_pending_q <= 0;
            terminal_ack_q <= ~terminal_ack_q;
        end else if (engine_status_valid_i && engine_status_ready_i && (|engine_status_i[2:1])) begin
            terminal_pending_q <= 1;
        end
    end

    // synopsys translate_off
    a_offer_accepted: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        cdc_cfg_valid_o |-> cdc_cfg_ready_i)
        else $fatal(1, "CTRL: config offer found the mailbox busy");
    a_dispatch_owned: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        cdc_cfg_valid_o |-> aes_granted_i)
        else $fatal(1, "CTRL: dispatch without AES ownership");
    a_pll_apply_parked: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        !$stable({pll_enable_o, pll_div_o}) |-> aes_parked_i)
        else $fatal(1, "CTRL: PLL change applied with the owner not parked");
    // synopsys translate_on
endmodule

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
    wire pll_enable_request, owner_request, pll_enable_applied;
    wire [1:0] pll_div_request, pll_div_applied;
    wire aes_parked, aes_granted, select_aes_d;

    wire spi_cfg_valid, spi_cfg_ready, spi_status_valid, dispatch, cdc_cfg_ready;
    wire [11:0] spi_status;
    wire [355:0] spi_cfg, engine_cfg;
    wire engine_cfg_valid, engine_cfg_ready;
    wire engine_status_valid, engine_status_ready, cdc_status_valid;
    wire [11:0] engine_status, cdc_status;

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
    minisoc_ctrl ctrl (
        .clk(clk), .ctrl_rst_n(ctrl_rst_n), .sys_clk(sys_clk), .transport_rst_n(transport_rst_n),
        .spi_cfg_valid_i(spi_cfg_valid), .spi_cfg_ready_o(spi_cfg_ready),
        .spi_status_valid_o(spi_status_valid), .spi_status_o(spi_status),
        .owner_request_i(owner_request), .pll_enable_request_i(pll_enable_request),
        .pll_div_request_i(pll_div_request), .pll_locked_i(pll_locked),
        .pll_enable_o(pll_enable_applied), .pll_div_o(pll_div_applied),
        .cdc_cfg_valid_o(dispatch), .cdc_cfg_ready_i(cdc_cfg_ready),
        .cdc_status_valid_i(cdc_status_valid), .cdc_status_i(cdc_status),
        .engine_status_valid_i(engine_status_valid), .engine_status_ready_i(engine_status_ready),
        .engine_status_i(engine_status), .select_aes_d_o(select_aes_d),
        .aes_granted_i(aes_granted), .aes_parked_i(aes_parked)
    );

    // Diagnostics local to the peripheral are intentionally left off the public interface.
    minisoc_spi spi (
        .clk(clk), .rst_n(rst_n), .spi_sclk(spi_sclk), .spi_cs_n(spi_cs_n),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .cfg_valid_o(spi_cfg_valid), .cfg_ready_i(spi_cfg_ready), .cfg_o(spi_cfg),
        .status_valid_i(spi_status_valid), .status_i(spi_status),
        .pll_locked_i(pll_locked), .mem_sel_aes_o(owner_request),
        .pll_enable_o(pll_enable_request), .pll_div_sel_o(pll_div_request),
        .overrun_o(unused_overrun), .command_reject_o(unused_command_reject)
    );

    minisoc_pll_mock pll (
        .clk(clk), .rst_n(rst_n), .pll_enable_i(pll_enable_applied),
        .pll_div_sel_i(pll_div_applied), .sys_clk(sys_clk), .locked_o(pll_locked)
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

    // D-W08-GLUE: the owner registers select_aes_d itself, a copy of
    // ctrl.select_aes_q, so its state machine starts from a local flop.
    minisoc_mem_owner #(.SELECT_FLOP(1)) owner (
        .clk(clk), .rst_n(rst_n), .mem_clk(mem_clk), .sys_clk(sys_clk),
        .select_aes_i(select_aes_d), .aes_granted_o(aes_granted), .aes_parked_o(aes_parked),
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

    // synopsys translate_off
    a_owner_select_copy: assert property (@(posedge clk) disable iff (!ctrl_rst_n)
        owner.select_q == ctrl.select_aes_q)
        else $fatal(1, "TOP: owner select copy differs from ctrl.select_aes_q");
    // synopsys translate_on
endmodule
`default_nettype wire
