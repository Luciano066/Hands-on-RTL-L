`timescale 1ns/1ps
`default_nettype none

module minisoc_top_tb;
    localparam logic [127:0] NIST_KEY = 128'h2b7e151628aed2a6abf7158809cf4f3c;
    localparam logic [127:0] CBC_IV = 128'h000102030405060708090a0b0c0d0e0f;
    localparam logic [127:0] CTR_KEY = 128'h000102030405060708090a0b0c0d0e0f;
    localparam logic [127:0] CTR_IV = 128'hdeadbeef00112233445566778899aabb;
    localparam logic [31:0] SENTINEL = 32'hf102d3e4;

    logic clk = 0, rst_n = 1, spi_sclk = 0, spi_cs_n = 1, spi_mosi = 0;
    logic mem_clk = 0, run_mem = 1, mem_i_wr_en = 0;
    logic [31:0] mem_i_data = 0;
    logic [9:0] mem_i_addr = 0;
    wire spi_miso;
    wire [31:0] mem_o_data;
    always #250ps clk = ~clk; // 2 GHz nominal reference, simulation only.
    always #2.5 if (run_mem) mem_clk = ~mem_clk;
    minisoc_top dut (.*);

    logic [127:0] plain [0:3], ecb [0:3], cbc [0:3], ctr [0:5];
    int checks = 0, operations = 0, spi_frames = 0;
    int first_cycles = 0, max_cycles = 0, sys_edges = 0;
    logic [31:0] status_word;
    logic [31:0] actual_word;

    // Control observations are only for phase-directed reset/latency tests.
    // All RAM preload, readback and comparisons use the external ports.
    always @(posedge dut.sys_clk) sys_edges++;

    task automatic check(input logic ok, input string description);
        if (ok !== 1'b1) $fatal(1, "TOP t=%0t %s", $time, description);
        checks++;
    endtask

    task automatic shift_frame(input logic [39:0] tx, output logic [39:0] rx);
        spi_cs_n = 0;
        for (int bit_index = 39; bit_index >= 0; bit_index--) begin
            spi_mosi = tx[bit_index];
            #20; spi_sclk = 1; rx[bit_index] = spi_miso;
            #20; spi_sclk = 0;
        end
    endtask

    task automatic frame(input logic [39:0] tx, output logic [39:0] rx);
        shift_frame(tx, rx);
        #1; spi_cs_n = 1;
        #8; // D22: exceeds 12 active reference cycles (6 ns).
        spi_frames++;
    endtask

    task automatic collide_start_with_completion;
        logic [39:0] ignored;
        // With /8, a terminal snapshot becomes valid 4 ns before sys_clk
        // launches it. SPI adds one clk cycle relative to the status mailbox,
        // so release CS one reference period before that launch.
        shift_frame({1'b0,6'd11,1'b0,32'd1}, ignored);
        wait (dut.engine_status_valid && dut.engine_status[1]);
        #3501ps; spi_cs_n = 1;
        do @(posedge clk); while (!(dut.cdc_status_valid && dut.cdc_status[1]));
        check(dut.spi.frame_valid, "START and terminal snapshot reached the SPI bank together");
        // D-W08-CLK: the SPI bank registers frame and status, then acts on
        // both one clk cycle later.
        @(posedge clk); #1ps;
        check(dut.unused_command_reject, "terminal status takes priority over concurrent START");
        #8;
        spi_frames++;
    endtask

    task automatic reg_write(input logic [5:0] address, input logic [31:0] data);
        logic [39:0] rx;
        frame({1'b0,address,1'b0,data}, rx);
    endtask

    task automatic reg_read(input logic [5:0] address, output logic [31:0] data);
        logic [39:0] rx;
        frame({1'b1,address,1'b0,32'b0}, rx);
        frame(40'h7e00000000, rx);
        check(rx[39:32] === 8'h00, "D22 read prefix");
        data = rx[31:0];
    endtask

    task automatic wait_lock;
        logic [31:0] data;
        for (int i = 0; i < 8; i++) begin
            reg_read(15, data);
            if (data[0] === 1'b1) return;
        end
        $fatal(1, "PLL did not lock");
    endtask

    task automatic set_system(input logic owner_aes, input logic enable, input logic [1:0] div);
        reg_write(14, {28'b0,div,enable,owner_aes});
        #60; // Host quiescence and running clocks, D26.
    endtask

    task automatic reset_top;
        spi_cs_n = 1; spi_sclk = 0; mem_i_wr_en = 0;
        rst_n = 0;
        #11; rst_n = 1;
        repeat (3) begin // D21 priming with CS high.
            #20; spi_sclk = 1; #20; spi_sclk = 0;
        end
        #30;
    endtask

    task automatic mem_write(input int address, input logic [31:0] data);
        @(negedge mem_clk);
        mem_i_addr = 10'(address); mem_i_data = data; mem_i_wr_en = 1;
        @(negedge mem_clk); mem_i_wr_en = 0;
    endtask

    task automatic mem_read(input int address, output logic [31:0] data);
        @(negedge mem_clk);
        mem_i_addr = 10'(address); mem_i_wr_en = 0;
        @(posedge mem_clk); #1; data = mem_o_data;
    endtask

    task automatic expect_word(input int address, input logic [31:0] expected);
        logic [31:0] data;
        mem_read(address, data);
        check(data === expected, $sformatf("RAM[%0d] expected=%08x actual=%08x", address, expected, data));
    endtask

    task automatic write_block(input int address, input logic [127:0] value);
        for (int word_index = 0; word_index < 4; word_index++)
            mem_write(4*address + word_index, value[127 - 32*word_index -: 32]);
    endtask

    task automatic check_block(input int address, input logic [127:0] value);
        for (int word_index = 0; word_index < 4; word_index++)
            expect_word(4*address + word_index, value[127 - 32*word_index -: 32]);
    endtask

    task automatic configure(input logic [127:0] key, input logic [127:0] iv,
                             input logic [63:0] counter, input logic [31:0] count);
        for (int i = 0; i < 4; i++) begin
            reg_write(6'(i), key[127-32*i -: 32]);
            reg_write(6'(i+4), iv[127-32*i -: 32]);
        end
        reg_write(8, counter[63:32]);
        reg_write(9, counter[31:0]);
        reg_write(10, count);
    endtask

    task automatic launch(input logic [2:0] mode, input logic decrypt);
        reg_write(11, {27'b0,mode,decrypt,1'b1});
    endtask

    task automatic wait_done(input int count);
        logic [31:0] data;
        logic [8:0] previous;
        previous = 0;
        for (int attempt = 0; attempt < 64; attempt++) begin
            reg_read(12, data);
            check(data[2] === 1'b0, "unexpected AES error");
            check(data[11:3] >= previous && data[11:3] <= 9'(count), "progress monotonic and bounded");
            previous = data[11:3];
            if (data[1] === 1'b1) begin
                check(data[0] === 1'b0 && data[11:3] == 9'(count), "terminal DONE/block count");
                operations++;
                return;
            end
            check(data[0] === 1'b1, "accepted command still BUSY");
        end
        $fatal(1, "terminal status timeout");
    endtask

    task automatic expect_error;
        logic [31:0] data;
        reg_read(12, data);
        check(data[2] === 1'b1 && data[0] === 1'b0, "START rejected without stuck BUSY");
    endtask

    task automatic measure(input int blocks, output int latency);
        int accepted_edge;
        do @(posedge dut.sys_clk); while (!(dut.engine_cfg_valid && dut.engine_cfg_ready));
        #1ps; accepted_edge = sys_edges;
        do @(posedge dut.sys_clk); while (!(dut.engine_status_valid && dut.engine_status_ready &&
                                          dut.engine_status[1]));
        #1ps;
        latency = sys_edges - accepted_edge;
        check(dut.engine_status[11:3] == 9'(blocks), "latency measurement tracks terminal count");
    endtask

    task automatic crypto_case(input logic [2:0] mode, input bit decrypt, input int count,
                               input logic [1:0] div, input bit track_latency);
        logic [127:0] input_block, expected_block;
        int latency;
        set_system(0, 1, div); wait_lock();
        if (count < 256) mem_write(1023, SENTINEL);
        if (mode == 5) configure(CTR_KEY, CTR_IV, 64'hfffffffffffffffe, count);
        else configure(NIST_KEY, CBC_IV, 64'b0, count);
        for (int i = 0; i < count; i++) begin
            case (mode)
                3'd0: input_block = decrypt ? ecb[i%4] : plain[i%4];
                3'd1: input_block = decrypt ? cbc[i] : plain[i];
                default: input_block = decrypt ? ctr[i] : plain[i];
            endcase
            write_block(i, input_block);
        end
        set_system(1, 1, div);
        if (track_latency) begin
            fork
                launch(mode, decrypt);
                measure(count, latency);
            join
            if (count == 1) first_cycles = latency;
            if (count == 256) max_cycles = latency;
        end else launch(mode, decrypt);
        wait_done(count);
        set_system(0, 1, div);
        for (int i = 0; i < count; i++) begin
            case (mode)
                3'd0: expected_block = decrypt ? plain[i%4] : ecb[i%4];
                3'd1: expected_block = decrypt ? plain[i] : cbc[i];
                default: expected_block = decrypt ? plain[i] : ctr[i];
            endcase
            check_block(i, expected_block);
        end
        if (count < 256) expect_word(1023, SENTINEL);
    endtask

    task automatic abort_operation(input int phase);
        set_system(0, 1, 0); wait_lock();
        configure(NIST_KEY, CBC_IV, 0, 1);
        write_block(0, plain[0]); mem_write(1023, SENTINEL);
        set_system(1, 1, 0);
        fork
            launch(0, 0);
            begin
                do @(posedge dut.sys_clk); while (!(dut.aes_mem_en && !dut.aes_mem_we));
                if (phase == 1) repeat (12) @(posedge dut.sys_clk);
                if (phase == 2) begin
                    do @(posedge dut.sys_clk); while (!(dut.aes_mem_en && dut.aes_mem_we));
                    check(dut.aes_mem_addr == 0, "reset injected after first write edge");
                end
                #50ps; rst_n = 0;
            end
        join
        reset_top(); wait_lock();
        reg_read(12, status_word);
        check(status_word[11:0] === 12'd0, "reset cleared status and transport without ghost completion");
        expect_word(1023, SENTINEL);
        if (phase == 2) begin
            expect_word(0, ecb[0][127:96]);
            expect_word(1, plain[0][95:64]);
            expect_word(2, plain[0][63:32]);
            expect_word(3, plain[0][31:0]);
        end else check_block(0, plain[0]);
    endtask

    // Block Guide section 9: the 14 programming-model steps, in order.
    task automatic programming_model_case;
        logic [31:0] data;
        $display("MODELO PASSO 01: MEM_SEL_AES=0 (PLL desligada ate o passo 8)");
        set_system(0, 0, 0);
        reg_read(15, data); check(data[0] === 1'b0, "step 1: PLL unlocked before step 8");
        $display("MODELO PASSO 02: blocos de entrada via MEMORY DATA");
        for (int i = 0; i < 4; i++) write_block(i, plain[i]);
        mem_write(1023, SENTINEL);
        $display("MODELO PASSO 03: KEY0..KEY3");
        for (int i = 0; i < 4; i++) reg_write(6'(i), NIST_KEY[127-32*i -: 32]);
        $display("MODELO PASSO 04: IV0..IV3");
        for (int i = 0; i < 4; i++) reg_write(6'(i+4), CBC_IV[127-32*i -: 32]);
        $display("MODELO PASSO 05: COUNTER_HI/COUNTER_LO");
        reg_write(8, 32'b0); reg_write(9, 32'b0);
        $display("MODELO PASSO 06: NUM_BLOCKS=4");
        reg_write(10, 4);
        $display("MODELO PASSO 07: MODE e DECRYPT em AES_CONTROL, sem START");
        reg_write(11, {27'b0, 3'd1, 1'b0, 1'b0});
        reg_read(11, data); check(data[4:0] === {3'd1, 1'b0, 1'b0}, "step 7: AES_CONTROL holds MODE/DECRYPT");
        reg_read(12, data); check(data[2:0] === 3'b000, "step 7: no operation started");
        $display("MODELO PASSO 08: PLL_DIV_SEL=/2 e PLL_ENABLE=1");
        set_system(0, 1, 2'd1);
        $display("MODELO PASSO 09: SYSTEM_STATUS ate PLL_LOCKED=1");
        wait_lock();
        $display("MODELO PASSO 10: MEM_SEL_AES=1");
        set_system(1, 1, 2'd1);
        $display("MODELO PASSO 11: START=1 em AES_CONTROL");
        launch(3'd1, 1'b0);
        $display("MODELO PASSO 12: AES_STATUS ate DONE=1, ERROR=0");
        wait_done(4);
        $display("MODELO PASSO 13: MEM_SEL_AES=0");
        set_system(0, 1, 2'd1);
        $display("MODELO PASSO 14: blocos resultantes via MEMORY DATA");
        for (int i = 0; i < 4; i++) check_block(i, cbc[i]);
        expect_word(1023, SENTINEL);
        $display("MODELO DE PROGRAMACAO PASS: 14 passos da secao 9");
    endtask

    initial begin
        #10ms;
        $fatal(1, "top-level watchdog");
    end

    initial begin
        // NIST AES-ECB/AES-CBC examples. CTR fixture uses the separate .NET AES oracle.
        plain[0]=128'h6bc1bee22e409f96e93d7e117393172a; plain[1]=128'hae2d8a571e03ac9c9eb76fac45af8e51;
        plain[2]=128'h30c81c46a35ce411e5fbc1191a0a52ef; plain[3]=128'hf69f2445df4f9b17ad2b417be66c3710;
        ecb[0]=128'h3ad77bb40d7a3660a89ecaf32466ef97; ecb[1]=128'hf5d3d58503b9699de785895a96fdbaaf;
        ecb[2]=128'h43b1cd7f598ece23881b00e3ed030688; ecb[3]=128'h7b0c785e27e8ad3f8223207104725dd4;
        cbc[0]=128'h7649abac8119b246cee98e9b12e9197d; cbc[1]=128'h5086cb9b507219ee95db113a917678b2;
        cbc[2]=128'h73bed6b8e3c1743b7116e69e22229516; cbc[3]=128'h3ff1caa1681fac09120eca307586e1a7;
        $readmemh("tb/vectors/w06_aes_ctr.mem", ctr);
        reset_top(); wait_lock();
        programming_model_case();
        crypto_case(0, 0,   1, 0, 1);
        crypto_case(0, 1, 255, 1, 0);
        crypto_case(1, 0,   4, 2, 0);
        crypto_case(1, 1,   4, 3, 0);
        crypto_case(5, 0,   4, 1, 0);
        crypto_case(5, 1,   2, 3, 0);
        crypto_case(0, 0, 256, 3, 1);

        // Invalid requests must leave RAM intact and allow a subsequent START.
        set_system(0, 1, 0); wait_lock();
        write_block(0, plain[0]); configure(NIST_KEY, CBC_IV, 0, 1);
        launch(0, 0); expect_error(); // External is effective owner.
        set_system(1, 0, 0);
        reg_read(15, actual_word); check(actual_word[0] === 1'b0, "disabled PLL is unlocked");
        launch(0, 0); expect_error(); // Request reaches bank before lock.
        set_system(1, 1, 0); wait_lock();
        reg_write(10, 0); launch(0, 0); expect_error();
        reg_write(10, 257); launch(0, 0); expect_error();
        reg_write(10, 513); launch(0, 0); expect_error();
        reg_write(10, 1);
        launch(6, 0); expect_error();
        launch(2, 0); expect_error();
        launch(3, 0); expect_error();
        launch(4, 0); expect_error();
        set_system(0, 1, 0); check_block(0, plain[0]);

        // A stopped external clock cannot acknowledge handoff. The SPI
        // request is visible but a premature START fails until it resumes.
        @(negedge mem_clk); run_mem = 0;
        set_system(1, 1, 0); launch(0, 0); expect_error();
        run_mem = 1; #60;
        launch(0, 0); wait_done(1); set_system(0, 1, 0); check_block(0, ecb[0]);

        // A long /8 operation remains in flight across SPI writes. Pause the
        // SPI clock between commands and request owner + PLL changes mid-run.
        set_system(0, 1, 3); wait_lock();
        configure(NIST_KEY, CBC_IV, 0, 256);
        for (int i = 0; i < 256; i++) write_block(i, plain[i%4]);
        set_system(1, 1, 3); launch(0, 0);
        #100; // SCLK stays low.
        reg_read(12, status_word);
        check(status_word[0] === 1'b1 && status_word[11:3] > 0 && status_word[11:3] < 256,
              "progress visible after paused SPI");
        launch(1, 1); // Occupied START must not capture a second operation.
        reg_write(0, 32'h12345678); // Later KEY write must not affect captured operation.
        set_system(0, 0, 0); // Defer release and disable until terminal ACK.
        reg_read(15, actual_word); check(actual_word[0] === 1'b1, "PLL kept locked while busy");
        reg_read(14, actual_word); check(actual_word[3:0] === 4'd0, "SYSTEM_CONTROL reflects pending request");
        mem_write(0, 32'hbad0beef); // Non-owner write ignored by RAM.
        collide_start_with_completion();
        wait_done(256);
        reg_read(15, actual_word); check(actual_word[0] === 1'b0, "deferred PLL disable applied");
        for (int i = 0; i < 256; i++) check_block(i, ecb[i%4]);
        reg_read(12, status_word); check(status_word[11:0] == 12'h802, "sticky terminal status after clock stops");
        reg_read(0, actual_word); check(actual_word === 32'h12345678, "bank retains the next KEY word");

        // Disable/relock preserves mailbox history. External RAM also
        // preserves data across coordinated global reset, including partial writes.
        crypto_case(1, 0, 2, 0, 0);
        set_system(1, 1, 0);
        set_system(1, 1, 2); // Temporary park despite requested AES ownership.
        wait_lock();
        launch(1, 1); wait_done(2);
        set_system(0, 1, 2); check_block(0, plain[0]); check_block(1, plain[1]);
        for (int phase = 0; phase < 3; phase++) abort_operation(phase);
        crypto_case(0, 0, 1, 1, 0);

        $display("MINISOC TOP TEST PASS: %0d checks, %0d SPI frames, %0d completed operations, 3 phase resets", checks, spi_frames, operations);
        $display("TOP LATENCY cfg consumption to terminal mailbox launch: 1 block=%0d, 256 blocks=%0d sys_clk cycles", first_cycles, max_cycles);
        $finish;
    end
endmodule
`default_nettype wire
