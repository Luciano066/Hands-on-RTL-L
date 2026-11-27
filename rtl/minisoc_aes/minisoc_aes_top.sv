`timescale 1ns/1ps
`default_nettype none

// Multiblock engine in the sys_clk domain. Its RAM port uses D25: a read
// requested on edge N updates mem_data_i for capture on edge N+1.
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
    phase_t phase_q;

    logic [127:0] key_q, chaining_q, input_block_q, write_block_q;
    logic [63:0] counter_q;
    logic [8:0] num_blocks_q, completed_q;
    logic [2:0] mode_q;
    logic decrypt_q;
    logic [1:0] word_q;

    wire [31:0] requested_blocks = cfg_i[35:4];
    wire [2:0] requested_mode = cfg_i[3:1];
    wire valid_count = requested_blocks >= 32'd1 && requested_blocks <= 32'd256;
    wire valid_mode = requested_mode == MODE_ECB || requested_mode == MODE_CBC ||
                      requested_mode == MODE_CTR;

    logic [127:0] core_data_i, core_data_o, output_block;
    logic core_start, core_busy, core_done, core_decrypt;
    wire [8:0] next_completed = completed_q + 9'd1;

    assign cfg_ready_o = rst_n && phase_q == IDLE;
    assign status_valid_o = phase_q == REPORT_STATUS;
    assign mem_en_o = phase_q == READ_REQUEST || phase_q == WRITE_BACK;
    assign mem_wr_en_o = phase_q == WRITE_BACK;
    // The largest active block index is 255. completed_q retains the ninth
    // bit for reporting 256 after the last write, when there is no new access.
    assign mem_addr_o = mem_en_o ? {completed_q[7:0], word_q} : 10'd0;
    assign mem_data_o = mem_wr_en_o ? write_block_q[127:96] : 32'd0;

    assign core_start = phase_q == CORE_START && !core_busy;
    assign core_decrypt = decrypt_q && mode_q != MODE_CTR;
    always @* begin
        core_data_i = input_block_q;
        if (mode_q == MODE_CBC && !decrypt_q)
            core_data_i = input_block_q ^ chaining_q;
        else if (mode_q == MODE_CTR)
            core_data_i = chaining_q ^ {64'd0, counter_q};

        output_block = core_data_o;
        if (mode_q == MODE_CBC && decrypt_q)
            output_block = core_data_o ^ chaining_q;
        else if (mode_q == MODE_CTR)
            output_block = input_block_q ^ core_data_o;
    end

    minisoc_aes_core core (
        .clk(clk), .rst_n(rst_n), .start_i(core_start), .decrypt_i(core_decrypt),
        .key_i(key_q), .data_i(core_data_i), .busy_o(core_busy),
        .done_o(core_done), .data_o(core_data_o)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase_q <= IDLE;
            key_q <= 0;
            chaining_q <= 0;
            counter_q <= 0;
            num_blocks_q <= 0;
            completed_q <= 0;
            mode_q <= 0;
            decrypt_q <= 0;
            word_q <= 0;
            input_block_q <= 0;
            write_block_q <= 0;
            status_o <= 0;
        end else begin
            case (phase_q)
                IDLE: if (cfg_valid_i) begin
                    completed_q <= 0;
                    word_q <= 0;
                    if (valid_count && valid_mode) begin
                        key_q <= cfg_i[355:228];
                        chaining_q <= cfg_i[227:100];
                        counter_q <= cfg_i[99:36];
                        num_blocks_q <= requested_blocks[8:0];
                        mode_q <= requested_mode;
                        decrypt_q <= cfg_i[0];
                        phase_q <= READ_REQUEST;
                    end else begin
                        status_o <= {9'd0, 3'b100};
                        phase_q <= REPORT_STATUS;
                    end
                end

                READ_REQUEST: phase_q <= READ_CAPTURE;

                READ_CAPTURE: begin
                    input_block_q <= {input_block_q[95:0], mem_data_i};
                    word_q <= word_q + 2'd1;
                    if (word_q == 2'd3) phase_q <= CORE_START;
                    else phase_q <= READ_REQUEST;
                end

                CORE_START: if (!core_busy) phase_q <= CORE_WAIT;

                CORE_WAIT: if (core_done) begin
                    write_block_q <= output_block;
                    // A CBC decrypt feeds back the original ciphertext, which
                    // would otherwise be destroyed by the in-place write.
                    if (mode_q == MODE_CBC)
                        chaining_q <= decrypt_q ? input_block_q : core_data_o;
                    phase_q <= WRITE_BACK;
                end

                WRITE_BACK: begin
                    write_block_q <= {write_block_q[95:0], 32'd0};
                    word_q <= word_q + 2'd1;
                    if (word_q == 2'd3) begin
                        completed_q <= next_completed;
                        // D28: use the initial counter on block zero, then
                        // increment the entire 64-bit counter modulo 2^64.
                        if (mode_q == MODE_CTR) counter_q <= counter_q + 64'd1;
                        status_o <= {next_completed,
                                     (next_completed == num_blocks_q ? 3'b010 : 3'b001)};
                        phase_q <= REPORT_STATUS;
                    end
                end

                REPORT_STATUS: if (status_ready_i) begin
                    if (status_o[0]) phase_q <= READ_REQUEST;
                    else phase_q <= IDLE;
                end

                default: phase_q <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
