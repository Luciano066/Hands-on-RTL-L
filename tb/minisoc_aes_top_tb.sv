`timescale 1ns/1ps
`default_nettype none

module minisoc_aes_top_tb;
    localparam logic [127:0] NIST_KEY = 128'h2b7e151628aed2a6abf7158809cf4f3c;
    localparam logic [127:0] FIPS_KEY = 128'h000102030405060708090a0b0c0d0e0f;
    localparam logic [127:0] CBC_IV = 128'h000102030405060708090a0b0c0d0e0f;
    localparam logic [127:0] CTR_IV = 128'hdeadbeef00112233445566778899aabb;
    localparam logic [127:0] CTR_CARRY_IV = 128'hfedcba98765432100123456789abcdef;
    localparam logic [127:0] FIPS_PLAIN = 128'h00112233445566778899aabbccddeeff;
    localparam logic [127:0] FIPS_CIPHER = 128'h69c4e0d86a7b0430d8cdb78070b4c55a;

    logic clk;
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end
    logic rst_n = 1, cfg_valid_i = 0, status_ready_i = 0;
    logic [355:0] cfg_i = 0;
    logic cfg_ready_o, status_valid_o, mem_en_o, mem_wr_en_o;
    logic [11:0] status_o;
    logic [9:0] mem_addr_o;
    logic [31:0] mem_data_i, mem_data_o;
    logic [31:0] model_ram [0:1023];
    logic [127:0] pt [0:3], ecb_ct [0:3], cbc_ct [0:3], ctr_ct [0:5];
    logic [127:0] expected [0:255];
    int checks = 0, cycle, consumed = 0, rejected = 0, aborted = 0;
    int reads, writes, cfg_cycle, latency_one, latency_256;
    // D-W08-MCP / D-CP-R9: core latency (10*KEY + 11*ROUND + 6) plus 19
    // cycles of RAM, handshakes, result load, writes and status per block
    // (195 per block with 10 cycles per round and 6 per key step).
    localparam int BLOCK_LAT = 10 * aes_transforms_pkg::AES_KEY_CYCLES +
                               11 * aes_transforms_pkg::AES_ROUND_CYCLES + 25;
    // D-CP1A: one CHECK cycle per operation, between acceptance and the
    // first RAM read or the ERROR status.
    localparam int OP_LAT = 1;
    bit track_ram = 0;

    minisoc_aes_top dut (.*);

    task automatic check(input logic condition, input string label_text);
        if (condition !== 1'b1)
            $fatal(1, "ENGINE cycle=%0d reads=%0d writes=%0d status=%03h: %s",
                   cycle, reads, writes, status_o, label_text);
        checks++;
    endtask

    // Independent D25 RAM model and address/transaction scoreboard.
    // No access to the processor's internal state or AES implementation.
    always @(posedge clk) begin
        cycle <= cycle + 1;
        if (!track_ram) begin
            reads <= 0;
            writes <= 0;
        end
        if (mem_en_o) begin
            check(track_ram, "unexpected RAM access");
            if (mem_wr_en_o) begin
                check(int'(mem_addr_o) == writes, "write order and address range");
                check(reads == ((writes / 4) + 1) * 4, "reads finish before first write");
                check(mem_data_o == expected[writes / 4][127 - (writes % 4)*32 -: 32],
                      "in-place write data");
                model_ram[mem_addr_o] <= mem_data_o;
                writes <= writes + 1;
            end else begin
                check(int'(mem_addr_o) == reads, "read order and address range");
                check(writes == (reads / 4) * 4, "previous block writes finish before next read");
                mem_data_i <= model_ram[mem_addr_o];
                reads <= reads + 1;
            end
        end
    end

    function automatic logic [31:0] sentinel(input int address);
        sentinel = 32'hd00d_ad5a ^ 32'(address);
    endfunction

    task automatic load_word_patterns;
        for (int i = 0; i < 1024; i++) model_ram[i] = sentinel(i);
    endtask

    task automatic load_block(input int index, input logic [127:0] value);
        for (int word_index = 0; word_index < 4; word_index++)
            model_ram[4*index + word_index] = value[127 - word_index*32 -: 32];
    endtask

    task automatic launch(
        input logic [127:0] key, iv,
        input logic [63:0] counter,
        input logic [31:0] count,
        input logic [2:0] mode,
        input bit decrypt
    );
        int waited;
        @(negedge clk);
        check(cfg_ready_o === 1'b0, "READY only answers a held VALID");
        track_ram = 1;
        cfg_i = {key, iv, counter, count, mode, decrypt};
        cfg_valid_i = 1;
        // D-CP-R9: standard valid/ready; VALID and data held until READY.
        waited = 0;
        do begin
            @(negedge clk);
            waited++;
        end while (cfg_ready_o !== 1'b1 && waited < 16);
        check(cfg_ready_o === 1'b1, "READY within 16 cycles of VALID");
        @(negedge clk);
        cfg_cycle = cycle;
        cfg_valid_i = 0;
        cfg_i = ~cfg_i;
        check(!cfg_ready_o, "request handshake accepted only once");
    endtask

    task automatic check_result(input int count);
        for (int i = 0; i < 1024; i++) begin
            if (i < 4*count)
                check(model_ram[i] === expected[i/4][127 - (i % 4)*32 -: 32],
                      "processed word matches reference");
            else
                check(model_ram[i] === sentinel(i), "address outside operation unchanged");
        end
    endtask

    task automatic finish_operation(input int count, stalled_cycles);
        logic [11:0] snapshot;
        for (int block_index = 1; block_index <= count; block_index++) begin
            while (!status_valid_o) @(negedge clk);
            snapshot = {9'(block_index), (block_index == count ? 3'b010 : 3'b001)};
            check(status_o === snapshot, "busy/done/count snapshot");
            check(reads == 4*block_index && writes == 4*block_index,
                  "count published only after all four writes");
            repeat (stalled_cycles) begin
                // Present a different START while status is stalled. The
                // engine must not claim it, regardless of cfg input changes.
                cfg_valid_i = 1;
                cfg_i = ~cfg_i;
                @(negedge clk);
                check(status_valid_o && status_o === snapshot, "snapshot retained under backpressure");
                check(!cfg_ready_o && !mem_en_o, "stalled snapshot blocks new work");
            end
            cfg_valid_i = 0;
            status_ready_i = 1;
            @(negedge clk);
            if (stalled_cycles != 0) status_ready_i = 0;
        end
        // D-CP-R9: the cycle after the status is read (ACK) returns to IDLE.
        @(negedge clk);
        check(!status_valid_o && !mem_en_o && !cfg_ready_o, "terminal consumption returns to idle");
        check(cycle - cfg_cycle == OP_LAT + (BLOCK_LAT + stalled_cycles) * count,
              "fixed per-block latency and status stall accounting");
        check_result(count);
        if (count == 1) latency_one = cycle - cfg_cycle;
        if (count == 256) latency_256 = cycle - cfg_cycle;
        status_ready_i = 0;
        track_ram = 0;
        consumed++;
    endtask

    task automatic run_case(
        input logic [2:0] mode,
        input bit decrypt,
        input int count, stalled_cycles,
        input logic [127:0] key, iv,
        input logic [63:0] counter,
        input int vector_offset = 0
    );
        logic [127:0] plain, cipher;
        load_word_patterns();
        for (int b = 0; b < count; b++) begin
            plain = pt[b % 4];
            case (mode)
                3'd0: cipher = ecb_ct[b % 4];
                3'd1: cipher = cbc_ct[b];
                3'd5: cipher = ctr_ct[vector_offset + b];
                default: $fatal(1, "unexpected mode in positive test");
            endcase
            if (mode == 0 && key == FIPS_KEY) begin
                plain = FIPS_PLAIN;
                cipher = FIPS_CIPHER;
            end
            load_block(b, decrypt ? cipher : plain);
            expected[b] = decrypt ? plain : cipher;
        end
        status_ready_i = stalled_cycles == 0;
        launch(key, iv, counter, 32'(count), mode, decrypt);
        finish_operation(count, stalled_cycles);
    endtask

    task automatic run_invalid(input logic [31:0] count, input logic [2:0] mode);
        load_word_patterns();
        launch(NIST_KEY, CBC_IV, 0, count, mode, 0);
        repeat (OP_LAT) begin
            check(!status_valid_o && !mem_en_o && !cfg_ready_o, "configuration check cycle");
            @(negedge clk);
        end
        check(status_valid_o && status_o === 12'h004, "single terminal error for invalid configuration");
        repeat (3) begin
            @(negedge clk);
            check(status_valid_o && status_o === 12'h004, "terminal error held until consumed");
            check(!mem_en_o && !cfg_ready_o, "invalid configuration cannot touch RAM");
        end
        status_ready_i = 1;
        @(negedge clk);
        status_ready_i = 0;
        check(!cfg_ready_o && !status_valid_o && !mem_en_o && reads == 0 && writes == 0,
              "reject and recover");
        check_result(0);
        track_ram = 0;
        rejected++;
    endtask

    task automatic run_reset(input int phase);
        int completed_writes;
        load_word_patterns();
        load_block(0, pt[0]);
        expected[0] = ecb_ct[0];
        launch(NIST_KEY, 0, 0, 1, 0, 0);
        case (phase)
            0: while (reads < 2) @(negedge clk);
            1: begin
                while (reads < 4) @(negedge clk);
                repeat (10) @(negedge clk);
            end
            2: while (writes < 2) @(negedge clk);
            3: while (!status_valid_o) @(negedge clk);
            default: $fatal(1, "unexpected reset phase");
        endcase
        check(writes == (phase < 2 ? 0 : (phase == 2 ? 2 : 4)), "reset injection reached intended phase");
        completed_writes = writes;
        #1; rst_n = 0;
        #1; check(!status_valid_o && !mem_en_o && !cfg_ready_o, "assert reset without a clock edge");
        @(negedge clk); rst_n = 1;
        repeat (40) begin
            @(negedge clk);
            check(!cfg_ready_o && !status_valid_o && !mem_en_o, "no ghost status or writes after reset");
        end
        for (int word_index = 0; word_index < 4; word_index++) begin
            if (word_index < completed_writes)
                check(model_ram[word_index] === ecb_ct[0][127 - word_index*32 -: 32],
                      "already committed writes survive reset");
            else
                check(model_ram[word_index] === pt[0][127 - word_index*32 -: 32],
                      "reset cancels remaining writes");
        end
        check(model_ram[4] === sentinel(4), "reset leaves next block alone");
        track_ram = 0;
        aborted++;
    endtask

    initial begin
        cycle = 0;
        // AES-128 ECB and CBC official examples from NIST SP 800-38A.
        pt[0] = 128'h6bc1bee22e409f96e93d7e117393172a;
        pt[1] = 128'hae2d8a571e03ac9c9eb76fac45af8e51;
        pt[2] = 128'h30c81c46a35ce411e5fbc1191a0a52ef;
        pt[3] = 128'hf69f2445df4f9b17ad2b417be66c3710;
        ecb_ct[0] = 128'h3ad77bb40d7a3660a89ecaf32466ef97;
        ecb_ct[1] = 128'hf5d3d58503b9699de785895a96fdbaaf;
        ecb_ct[2] = 128'h43b1cd7f598ece23881b00e3ed030688;
        ecb_ct[3] = 128'h7b0c785e27e8ad3f8223207104725dd4;
        cbc_ct[0] = 128'h7649abac8119b246cee98e9b12e9197d;
        cbc_ct[1] = 128'h5086cb9b507219ee95db113a917678b2;
        cbc_ct[2] = 128'h73bed6b8e3c1743b7116e69e22229516;
        cbc_ct[3] = 128'h3ff1caa1681fac09120eca307586e1a7;
        $readmemh("tb/vectors/w06_aes_ctr.mem", ctr_ct);
        for (int i = 0; i < 6; i++)
            check((^ctr_ct[i]) !== 1'bx, "independent CTR fixture loaded");

        #1; rst_n = 0;
        repeat (2) @(negedge clk);
        rst_n = 1;

        for (int direction = 0; direction < 2; direction++) begin
            run_case(0, 1'(direction), 1, 0, FIPS_KEY, 0, 0);
            run_case(0, 1'(direction), 4, 0, NIST_KEY, 0, 0);
            run_case(1, 1'(direction), 4, 3, NIST_KEY, CBC_IV, 0);
            run_case(5, 1'(direction), 4, 0, FIPS_KEY, CTR_IV, 64'hffff_ffff_ffff_fffe);
            run_case(5, 1'(direction), 2, 0, NIST_KEY, CTR_CARRY_IV, 64'h0000_000a_ffff_ffff, 4);
        end
        run_case(0, 0, 255, 0, NIST_KEY, 0, 0);
        run_case(0, 1, 256, 0, NIST_KEY, 0, 0);

        run_invalid(0, 0);
        run_invalid(257, 0);
        run_invalid(513, 0);
        run_invalid(32'h0001_0001, 0);
        for (int mode = 2; mode < 8; mode++) begin
            if (mode != 5) run_invalid(1, 3'(mode));
        end
        for (int phase = 0; phase < 4; phase++) run_reset(phase);
        run_case(0, 0, 1, 0, FIPS_KEY, 0, 0);

        $display("AES ENGINE TEST PASS: %0d checks, %0d operations, %0d rejections, %0d resets, latency=%0d cycles (1 block), %0d cycles (256 blocks)",
                 checks, consumed, rejected, aborted, latency_one, latency_256);
        $finish;
    end

    initial begin
        #20_000_000;
        $fatal(1, "TIMEOUT: multiblock engine");
    end
endmodule

`default_nettype wire
