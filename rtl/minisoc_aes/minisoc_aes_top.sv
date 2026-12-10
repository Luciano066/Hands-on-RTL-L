`timescale 1ns/1ps
`default_nettype none

// Multiblock engine in the sys_clk domain. Its RAM port uses D25: a read
// requested on edge N updates mem_data_i for capture on edge N+1.
// D-W08-RAMIO: every RAM port output comes straight from a flop. Address and
// write data are not gated; mem_en_o/mem_wr_en_o qualify them.
// D-W08-GLUE: one-hot copies of phase_q (in_*_q), loaded from phase_d on
// the same edge, drive every load enable and status output, so no 3-bit
// phase decode sits in front of the 128-bit enables. phase_q still drives
// the next-phase logic.
// D-W08-MODE: the mode and direction are held as decoded flags, loaded on
// the acceptance edge, so no 3-bit mode compare sits in front of the
// 128-bit selects either. Each block operand is an AND-XOR of flops.
module minisoc_aes_top (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         cfg_valid_i,
    output logic         cfg_ready_o,
    input  logic [355:0] cfg_i,
    output logic         status_valid_o,
    input  logic         status_ready_i,
    output logic [11:0]  status_o,
    output logic         mem_en_o,
    output logic         mem_wr_en_o,
    output logic [9:0]   mem_addr_o,
    output logic [31:0]  mem_data_o,
    input  logic [31:0]  mem_data_i
);
    localparam logic [2:0] MODE_ECB = 3'b000;
    localparam logic [2:0] MODE_CBC = 3'b001;
    localparam logic [2:0] MODE_CTR = 3'b101;

    typedef enum logic [2:0] {
        IDLE, READ_REQUEST, READ_CAPTURE, CORE_START, CORE_WAIT,
        WRITE_BACK, REPORT_STATUS
    } phase_t;
    phase_t phase_q, phase_d;

    logic [127:0] key_q, chaining_q, input_block_q, write_block_q;
    logic [63:0] counter_q;
    logic [8:0] num_blocks_q, completed_q;
    // Mode flags (D-W08-MODE): at most one of cbc_enc_q, cbc_dec_q and
    // ctr_q is set; all clear is ECB. chain_in_q and input_in_q select the
    // core input operands, core_dec_q is the core direction.
    logic cbc_enc_q, cbc_dec_q, ctr_q, chain_in_q, input_in_q, core_dec_q;
    logic mem_en_q, mem_we_q;
    logic [1:0] word_q;
    logic in_idle_q, in_capture_q, in_start_q, in_wait_q, in_write_q, in_report_q;
    logic ctr_carry_q;

    wire [31:0] requested_blocks = cfg_i[35:4];
    wire [2:0] requested_mode = cfg_i[3:1];
    wire valid_count = requested_blocks >= 32'd1 && requested_blocks <= 32'd256;
    wire valid_mode = requested_mode == MODE_ECB || requested_mode == MODE_CBC ||
                      requested_mode == MODE_CTR;

    logic [127:0] core_data_i, core_data_o, output_block;
    logic core_start, core_busy, core_done, core_decrypt;
    wire [8:0] next_completed = completed_q + 9'd1;

    assign cfg_ready_o = rst_n && in_idle_q;
    assign status_valid_o = in_report_q;
    // mem_en_q/mem_we_q equal (phase_q is READ_REQUEST or WRITE_BACK) and
    // (phase_q is WRITE_BACK): they are loaded from phase_d on the same edge.
    assign mem_en_o = mem_en_q;
    assign mem_wr_en_o = mem_we_q;
    // The largest active block index is 255. completed_q retains the ninth
    // bit for reporting 256 after the last write, when there is no new access.
    assign mem_addr_o = {completed_q[7:0], word_q};
    assign mem_data_o = write_block_q[127:96];

    // Next phase. The control block below only adds the side effects.
    always_comb begin
        phase_d = phase_q;
        case (phase_q)
            IDLE: if (cfg_valid_i)
                phase_d = (valid_count && valid_mode) ? READ_REQUEST : REPORT_STATUS;
            READ_REQUEST: phase_d = READ_CAPTURE;
            READ_CAPTURE: phase_d = (word_q == 2'd3) ? CORE_START : READ_REQUEST;
            CORE_START: if (!core_busy) phase_d = CORE_WAIT;
            CORE_WAIT: if (core_done) phase_d = WRITE_BACK;
            WRITE_BACK: if (word_q == 2'd3) phase_d = REPORT_STATUS;
            REPORT_STATUS: if (status_ready_i) phase_d = status_o[0] ? READ_REQUEST : IDLE;
            default: phase_d = IDLE;
        endcase
    end

    // The core ignores start_i while busy, and CORE_START waits for !core_busy.
    assign core_start = in_start_q;
    assign core_decrypt = core_dec_q;
    // ECB and CBC decrypt: input block. CBC encrypt: input ^ chaining.
    // CTR: chaining (nonce) ^ counter.
    assign core_data_i = ({128{input_in_q}} & input_block_q) ^
                         ({128{chain_in_q}} & chaining_q) ^
                         ({128{ctr_q}} & {64'd0, counter_q});
    // CBC decrypt: result ^ chaining. CTR: result ^ input block.
    assign output_block = core_data_o ^ ({128{cbc_dec_q}} & chaining_q) ^
                          ({128{ctr_q}} & input_block_q);

    minisoc_aes_core core (
        .clk(clk), .rst_n(rst_n), .start_i(core_start), .decrypt_i(core_decrypt),
        .key_i(key_q), .data_i(core_data_i), .busy_o(core_busy),
        .done_o(core_done), .data_o(core_data_o)
    );

    // Data flops: no reset (D-W08-RST). Each one is written before it is
    // used in an accepted operation; the RAM port qualifies what it shows.
    // The in_*_q flags are one-hot, so at most one branch below is active.
    always_ff @(posedge clk) begin
        // D-W08-CFG: track cfg_i throughout IDLE, so the acceptance edge
        // captures it without the NUM_BLOCKS/MODE checks in the load
        // enable. Loads for a rejected configuration are never used.
        if (in_idle_q) begin
            key_q <= cfg_i[355:228];
            chaining_q <= cfg_i[227:100];
            counter_q <= cfg_i[99:36];
        end
        if (in_capture_q) input_block_q <= {input_block_q[95:0], mem_data_i};
        if (in_wait_q && core_done) begin
            write_block_q <= output_block;
            // A CBC decrypt feeds back the original ciphertext, which
            // would otherwise be destroyed by the in-place write.
            if (cbc_dec_q) chaining_q <= input_block_q;
            if (cbc_enc_q) chaining_q <= core_data_o;
        end
        if (in_write_q) begin
            write_block_q <= {write_block_q[95:0], 32'd0};
            // D28: use the initial counter on block zero, then increment
            // the entire 64-bit counter modulo 2^64. D-W08-GLUE: the upper
            // half takes the carry one cycle later (REPORT_STATUS); the
            // counter is next read at CORE_START of the next block.
            if (word_q == 2'd3 && ctr_q) counter_q[31:0] <= counter_q[31:0] + 32'd1;
        end
        if (ctr_carry_q) counter_q[63:32] <= counter_q[63:32] + 32'd1;
    end

    // Control flops: asynchronous reset.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase_q <= IDLE;
            num_blocks_q <= 0;
            completed_q <= 0;
            cbc_enc_q <= 0;
            cbc_dec_q <= 0;
            ctr_q <= 0;
            chain_in_q <= 0;
            input_in_q <= 1;
            core_dec_q <= 0;
            word_q <= 0;
            status_o <= 0;
            mem_en_q <= 0;
            mem_we_q <= 0;
            in_idle_q <= 1;
            in_capture_q <= 0;
            in_start_q <= 0;
            in_wait_q <= 0;
            in_write_q <= 0;
            in_report_q <= 0;
            ctr_carry_q <= 0;
        end else begin
            phase_q <= phase_d;
            mem_en_q <= (phase_d == READ_REQUEST) || (phase_d == WRITE_BACK);
            mem_we_q <= (phase_d == WRITE_BACK);
            in_idle_q <= (phase_d == IDLE);
            in_capture_q <= (phase_d == READ_CAPTURE);
            in_start_q <= (phase_d == CORE_START);
            in_wait_q <= (phase_d == CORE_WAIT);
            in_write_q <= (phase_d == WRITE_BACK);
            in_report_q <= (phase_d == REPORT_STATUS);
            ctr_carry_q <= in_write_q && word_q == 2'd3 && ctr_q &&
                           (&counter_q[31:0]);
            if (in_idle_q && cfg_valid_i) begin
                completed_q <= 0;
                word_q <= 0;
                if (valid_count && valid_mode) begin
                    num_blocks_q <= requested_blocks[8:0];
                    cbc_enc_q <= requested_mode == MODE_CBC && !cfg_i[0];
                    cbc_dec_q <= requested_mode == MODE_CBC && cfg_i[0];
                    ctr_q <= requested_mode == MODE_CTR;
                    chain_in_q <= (requested_mode == MODE_CBC && !cfg_i[0]) ||
                                  requested_mode == MODE_CTR;
                    input_in_q <= requested_mode != MODE_CTR;
                    core_dec_q <= cfg_i[0] && requested_mode != MODE_CTR;
                end else status_o <= {9'd0, 3'b100};
            end
            if (in_capture_q) word_q <= word_q + 2'd1;
            if (in_write_q) begin
                word_q <= word_q + 2'd1;
                if (word_q == 2'd3) begin
                    completed_q <= next_completed;
                    status_o <= {next_completed,
                                 (next_completed == num_blocks_q ? 3'b010 : 3'b001)};
                end
            end
        end
    end

    // synopsys translate_off
    a_phase_flags: assert property (@(posedge clk) disable iff (!rst_n)
        {in_idle_q, in_capture_q, in_start_q, in_wait_q, in_write_q, in_report_q} ==
        {phase_q == IDLE, phase_q == READ_CAPTURE, phase_q == CORE_START,
         phase_q == CORE_WAIT, phase_q == WRITE_BACK, phase_q == REPORT_STATUS})
        else $fatal(1, "ENGINE: one-hot phase flags differ from phase_q");
    a_mode_flags: assert property (@(posedge clk) disable iff (!rst_n)
        $onehot0({cbc_enc_q, cbc_dec_q, ctr_q}) &&
        chain_in_q == (cbc_enc_q || ctr_q) && input_in_q == !ctr_q &&
        !(core_dec_q && (ctr_q || cbc_enc_q)) && (cbc_dec_q -> core_dec_q))
        else $fatal(1, "ENGINE: inconsistent mode flags");
    // synopsys translate_on
endmodule

`default_nettype wire
