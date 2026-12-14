`timescale 1ns/1ps
`default_nettype none

// D-CP-R9: one 32-bit SPI register with its own reset release. The clk
// reset of the SPI reached about 500 flops through a seven-cell tree and
// missed recovery at 2 GHz (words_q and response_q were 384 of them). Each
// register now hangs off a local release flop: asserted with the SPI reset,
// released one clk edge after it. The shared reset net drives only these
// release flops and the control registers. Nothing loads a register within
// a few clk edges of reset release (a frame takes 40 SCLK periods).
// D-CP-R10: the load enable is registered here in four copies, one per
// byte, so no flop drives more than 8 enables (the single load flop of the
// SPI drove all 32, and the DRC ECO buffered that net). The register loads
// one clk edge after load_i. data_i must hold for that edge: the receiver
// keeps the frame until the next one, and the read response comes from
// flops that only change with frames or status (see minisoc_spi).
module minisoc_spi_word (
    input wire clk, input wire rst_n,
    input wire load_i, input wire [31:0] data_i,
    output logic [31:0] word_q
);
    logic rst_q;
    logic [3:0] load_q;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_q <= 0;
        else rst_q <= 1;
    end
    always_ff @(posedge clk or negedge rst_q) begin
        if (!rst_q) begin
            load_q <= '0;
            word_q <= 0;
        end else begin
            load_q <= {4{load_i}};
            for (integer i = 0; i < 32; i = i + 1)
                if (load_q[i / 8]) word_q[i] <= data_i[i];
        end
    end
    // synopsys translate_off
    a_no_load_at_release: assert property (@(posedge clk) disable iff (!rst_n)
        !rst_q -> !load_i)
        else $fatal(1, "SPI word: load during the local reset release");
    a_load_copies: assert property (@(posedge clk) disable iff (!rst_n)
        load_q == {4{load_q[0]}})
        else $fatal(1, "SPI word: load copies differ");
    // synopsys translate_on
endmodule

// Week 5 internal peripheral. D21..D24 are PROVISIONAL; see spi_semana_05.md.
// No payload RAM, AES modes, PLL or top-level system is emulated here.
module minisoc_spi #(
    parameter logic [31:0] VERSION_VALUE = 32'h00000000 // P24 placeholder
) (
    input wire clk, input wire rst_n,
    input wire spi_sclk, input wire spi_cs_n, input wire spi_mosi,
    output wire spi_miso,
    output logic cfg_valid_o, input wire cfg_ready_i,
    // Atomic snapshot: {KEY, IV, COUNTER, NUM_BLOCKS, MODE, DECRYPT}.
    output logic [355:0] cfg_o,
    input wire status_valid_i, input wire [11:0] status_i,
    input wire pll_locked_i, // Must already be synchronous to clk.
    output wire mem_sel_aes_o, output wire pll_enable_o,
    output wire [1:0] pll_div_sel_o,
    output wire overrun_o, output logic command_reject_o
);
    wire clk_rst_n, spi_rst_n;
    wire [39:0] frame;
    wire frame_valid, frame_reject;
    wire [5:0] bit_count;
    wire [7:0] header;
    wire [31:0] words_q [0:10]; // D-CP-R9: minisoc_spi_word instances.
    logic [3:0] aes_control_q, system_control_q;
    logic count_ok_q; // D-W08-CLK: words_q[10] holds a valid NUM_BLOCKS.
    logic [11:0] status_q;
    wire [31:0] response_q; // D-CP-R9: minisoc_spi_word instance.
    logic response_pending_q;
    (* ASYNC_REG = "TRUE" *) logic [2:0] response_sync_q;
    logic [31:0] tx_q;
    logic miso_q;
    wire frame_rst_n = spi_rst_n && !spi_cs_n;
    wire [5:0] addr = frame[38:33];
    wire [31:0] wdata = frame[31:0];
    logic addr_valid;
    // D-W08-CLK stage-1 registers: one-hot actions decoded from the frame and
    // the status input, acted on one clk cycle later.
    logic act_reject_q, act_ack_q, act_read_q, act_ctrl_q, act_start_q, act_system_q;
    logic [5:0] freeze_q;
    logic [10:0] act_word_q;
    logic long_reject_q, status_valid_q;
    logic [11:0] status_in_q;
    // D-W08-GLUE read path: one-hot register select (stage 1), two partial
    // read words (stage 2), response (stage 3).
    logic [15:0] read_sel_q;
    logic read_wait_q;
    logic [31:0] read_low_q, read_high_q;
    logic [31:0] read_low, read_high;

    minisoc_reset_sync ctrl_reset (.clk(clk), .arst_n(rst_n), .rst_n(clk_rst_n));
    minisoc_reset_sync serial_reset (.clk(spi_sclk), .arst_n(rst_n), .rst_n(spi_rst_n));
    minisoc_spi_rx rx (
        .clk(clk), .clk_rst_n(clk_rst_n), .spi_sclk(spi_sclk), .spi_rst_n(spi_rst_n),
        .spi_cs_n(spi_cs_n), .spi_mosi(spi_mosi), .frame_o(frame),
        .frame_valid_o(frame_valid), .frame_reject_o(frame_reject),
        .overrun_o(overrun_o), .bit_count_o(bit_count), .header_o(header)
    );
    assign mem_sel_aes_o = system_control_q[0];
    assign pll_enable_o = system_control_q[1];
    assign pll_div_sel_o = system_control_q[3:2];

    // D22 return format: {8'h00, DATA}. The eight header clocks let the
    // persistent response event synchronize even when SCLK was stopped.
    // A complete valid NOP in clk is the response acknowledgement. Aborted
    // or long NOPs never consume it. A second read while pending is rejected.
    always_ff @(posedge spi_sclk or negedge spi_rst_n) begin
        if (!spi_rst_n) response_sync_q <= 0;
        else response_sync_q <= {response_sync_q[1:0], response_pending_q};
    end
    always_ff @(negedge spi_sclk or negedge frame_rst_n) begin
        if (!frame_rst_n) begin tx_q <= 0; miso_q <= 0; end
        else if (bit_count == 6'd8) begin
            if (header == 8'h7e && response_sync_q[2]) begin
                tx_q <= {response_q[30:0], 1'b0};
                miso_q <= response_q[31];
            end else begin tx_q <= 0; miso_q <= 0; end
        end else if (bit_count > 6'd8 && bit_count < 6'd40) begin
            miso_q <= tx_q[31];
            tx_q <= {tx_q[30:0], 1'b0};
        end else miso_q <= 0;
    end
    assign spi_miso = spi_cs_n ? 1'b0 : miso_q;

    assign addr_valid = (addr <= 6'h0f || addr == 6'h3f);

    // D-W08-GLUE: a read takes three clk cycles after the frame instead of
    // two. Stage 1 decodes the address one-hot, stage 2 forms two partial
    // words (registers 0..7 and 8..15) and stage 3 ORs them into response_q.
    // D-CP-R10: response_q loads one edge later still (its load copies), from
    // the partial words of that edge. The response is sent in the next frame,
    // at least 40 SCLK periods later, and registers change only on frames, so
    // the extra cycles are not visible; status_q and PLL lock are sampled one
    // cycle before response_q loads, as one coherent value.
    // Data flops: no reset, used only under read_wait_q (D-W08-RST).
    always_comb begin
        read_low = 32'b0;
        for (integer i=0; i<8; i=i+1)
            read_low = read_low | ({32{read_sel_q[i]}} & words_q[i]);
        read_high = ({32{read_sel_q[8]}} & words_q[8]) |
                    ({32{read_sel_q[9]}} & words_q[9]) |
                    ({32{read_sel_q[10]}} & words_q[10]) |
                    ({32{read_sel_q[11]}} & {27'b0, aes_control_q, 1'b0}) |
                    ({32{read_sel_q[12]}} & {20'b0, status_q}) |
                    ({32{read_sel_q[13]}} & VERSION_VALUE) |
                    ({32{read_sel_q[14]}} & {28'b0, system_control_q}) |
                    ({32{read_sel_q[15]}} & {31'b0, pll_locked_i});
    end
    always_ff @(posedge clk) begin
        for (integer i=0; i<16; i=i+1) read_sel_q[i] <= addr == i;
        read_low_q <= read_low;
        read_high_q <= read_high;
    end

    // D-W08-CLK: while no request is pending, cfg_o follows the snapshot a
    // START would take. The accepting edge also sets cfg_valid_o, which
    // freezes it, so its 333-bit load enable is one flop. Consumers read
    // cfg_o only under cfg_valid_o. No reset: it follows the reset words.
    // D-W08-FANOUT: freeze_q holds copies of cfg_valid_o, one per 64 bits
    // of cfg_o, so no single flop drives the whole snapshot enable.
    wire [355:0] snapshot = {words_q[0],words_q[1],words_q[2],words_q[3],
                             words_q[4],words_q[5],words_q[6],words_q[7],
                             words_q[8],words_q[9],words_q[10],wdata[4:1]};
    always_ff @(posedge clk) begin
        for (integer i = 0; i < 356; i = i + 1)
            if (!freeze_q[i / 64]) cfg_o[i] <= snapshot[i];
    end

    // D-W08-CLK stage 1. Each frame and each status pulse is registered here
    // and acted on one clk cycle later, so every load enable in stage 2 is a
    // flop. Frame and status take the same extra cycle: a START and a
    // completion that arrive together still meet and completion wins. The
    // receiver holds frame (wdata, addr) until the next frame, at least 40
    // SCLK periods later, so stage 2 still reads this frame.
    wire frame_ok = frame_valid && !frame[32] && addr_valid;
    wire frame_write = frame_ok && addr != 6'h3f && !frame[39];
    always_ff @(posedge clk or negedge clk_rst_n) begin
        if (!clk_rst_n) begin
            act_reject_q <= 0; act_ack_q <= 0; act_read_q <= 0; act_ctrl_q <= 0;
            act_start_q <= 0; act_system_q <= 0; act_word_q <= 0;
            long_reject_q <= 0; status_valid_q <= 0; read_wait_q <= 0;
        end else begin
            long_reject_q <= frame_reject;
            read_wait_q <= act_read_q;
            status_valid_q <= status_valid_i;
            // Rejections that do not depend on state: reserved bit or invalid
            // address, read-form NOP (only write-form NOP is the read ACK),
            // and writes to read-only registers.
            act_reject_q <= (frame_valid && (frame[32] || !addr_valid)) ||
                            (frame_ok && addr == 6'h3f && frame[39]) ||
                            (frame_write && (addr == 6'h0c || addr == 6'h0d || addr == 6'h0f));
            act_ack_q <= frame_ok && addr == 6'h3f && !frame[39];
            act_read_q <= frame_ok && addr != 6'h3f && frame[39];
            for (integer i=0; i<11; i=i+1) act_word_q[i] <= frame_write && addr == i;
            act_ctrl_q <= frame_write && addr == 6'h0b;
            act_start_q <= frame_write && addr == 6'h0b && wdata[0];
            act_system_q <= frame_write && addr == 6'h0e;
        end
    end
    // Data flop: no reset, read only under status_valid_q (D-W08-RST).
    always_ff @(posedge clk) status_in_q <= status_i;

    // Stage 2. D-CP-R9: words_q and response_q live in minisoc_spi_word
    // (local reset release). D-CP-R10: each one loads one clk edge after its
    // load_i (local load copies); the next frame is far later.
    for (genvar i = 0; i < 11; i++) begin : g_word
        minisoc_spi_word word (
            .clk(clk), .rst_n(clk_rst_n),
            .load_i(act_word_q[i]), .data_i(wdata), .word_q(words_q[i])
        );
    end
    minisoc_spi_word response (
        .clk(clk), .rst_n(clk_rst_n),
        .load_i(read_wait_q && !response_pending_q),
        .data_i(read_low_q | read_high_q), .word_q(response_q)
    );
    always_ff @(posedge clk or negedge clk_rst_n) begin
        if (!clk_rst_n) begin
            count_ok_q <= 0;
            aes_control_q <= 0;
            system_control_q <= 4'b0010; // D24: PLL bootstrap independent of SCLK.
            status_q <= 0; response_pending_q <= 0;
            cfg_valid_o <= 0; freeze_q <= '0; command_reject_o <= 0;
        end else begin
            command_reject_o <= long_reject_q || act_reject_q;
            if (cfg_valid_o && cfg_ready_i) begin
                cfg_valid_o <= 0;
                freeze_q <= '0;
            end
            // D24: status published only while an accepted operation is busy.
            // DONE/ERROR sticky; completion wins over a simultaneous START.
            if (status_valid_q && status_q[0]) begin
                status_q[11:3] <= status_in_q[11:3];
                status_q[0] <= status_in_q[0] && !status_in_q[1] && !status_in_q[2];
                status_q[1] <= status_q[1] | status_in_q[1];
                status_q[2] <= status_q[2] | status_in_q[2];
            end
            if (act_ack_q) response_pending_q <= 0;
            if (read_wait_q) begin
                // A second read while pending is rejected.
                // The response word loads one edge later (see above).
                if (response_pending_q) command_reject_o <= 1;
                else response_pending_q <= 1;
            end
            // One edge before words_q[10] loads: NUM_BLOCKS in 1..256.
            // Only a START in a later frame reads either one.
            if (act_word_q[10]) count_ok_q <= wdata != 0 && wdata <= 32'd256;
            if (act_ctrl_q) aes_control_q <= wdata[4:1];
            if (act_start_q) begin
                if (status_q[0] || cfg_valid_o || status_valid_q)
                    command_reject_o <= 1;
                else if (wdata[4:2] > 3'd5 || !count_ok_q)
                    status_q[2] <= 1;
                else begin
                    // cfg_o captures the snapshot on this edge.
                    cfg_valid_o <= 1;
                    freeze_q <= '1;
                    status_q <= 12'b001; // BUSY, clear sticky flags/count.
                end
            end
            if (act_system_q) system_control_q <= wdata[3:0];
        end
    end
    // synopsys translate_off
    a_freeze_copies: assert property (@(posedge clk) disable iff (!clk_rst_n)
        freeze_q == {6{cfg_valid_o}})
        else $fatal(1, "SPI: freeze_q copies differ from cfg_valid_o");
    // synopsys translate_on
endmodule
`default_nettype wire
