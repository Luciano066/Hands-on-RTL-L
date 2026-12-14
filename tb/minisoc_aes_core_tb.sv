`timescale 1ns/1ps
`default_nettype none

// Black-box tests: official KATs and local handshake/reset contract.
// Neither the datapath nor Key Expansion is used to compute expected values.
module minisoc_aes_core_tb;
    logic clk = 0;
    always #5 clk = ~clk;
    logic rst_n = 0, start_i = 0, decrypt_i = 0;
    logic [127:0] key_i = 0, data_i = 0;
    logic busy_o, done_o;
    logic [127:0] data_o;
    logic [127:0] plain [0:4];
    logic [127:0] cipher [0:4];
    logic [127:0] key_values [0:4];
    int checks = 0, completed = 0, cycle = 0;
    // D-W08-MCP: latency follows the cycles per window. D-CP-R9: start_i is
    // registered and accepted on the next edge; data_i is captured three
    // edges and key_i HOLD edges after the start sample; six edges in all
    // beyond the windows (176 cycles with 10 per round and 6 per key step).
    localparam int KEY_LAT = 10 * aes_transforms_pkg::AES_KEY_CYCLES;
    localparam int HOLD = 5;
    localparam int LAT = KEY_LAT + 11 * aes_transforms_pkg::AES_ROUND_CYCLES + 6;
    always @(posedge clk) cycle++;

    // D-CP-R12: the four reset copies are one reset here.
    minisoc_aes_core dut (.rst_n({4{rst_n}}), .*);

    task automatic check(input logic condition, input string label_text);
        if (condition !== 1'b1)
            $fatal(1, "CORE: cycle=%0d %s data=%032h", cycle, label_text, data_o);
        checks++;
    endtask

    task automatic tick;
        @(posedge clk); #1;
    endtask

    task automatic reset_now;
        @(negedge clk); #2;
        rst_n = 0; start_i = 0;
        #1;
        check({busy_o, done_o} === 2'b00, "asynchronous reset flags");
        // D-W08-RST: data_o has no reset; it is meaningful only with done_o.
        // idle_check still proves that no ghost result is published after reset.
        @(negedge clk); rst_n = 1;
    endtask

    task automatic launch(input int vector_index, input bit inverse_mode);
        logic [127:0] previous_result;
        previous_result = data_o;
        @(negedge clk);
        key_i = key_values[vector_index];
        data_i = inverse_mode ? cipher[vector_index] : plain[vector_index];
        decrypt_i = inverse_mode;
        start_i = 1;
        tick();
        // D-CP-R9: start sampled here; BUSY rises on the next edge.
        check({busy_o, done_o} === 2'b00, "start sampled; done cleared");
        check(data_o === previous_result, "acceptance retains prior result");
    endtask

    task automatic run_case(input int vector_index, input bit inverse_mode);
        logic [127:0] previous_result, expected_result;
        int accepted_cycle;
        previous_result = data_o;
        expected_result = inverse_mode ? plain[vector_index] : cipher[vector_index];
        launch(vector_index, inverse_mode);
        accepted_cycle = cycle;
        for (int n = 1; n <= LAT; n++) begin
            @(negedge clk);
            // Inputs and direction are deliberately changed after capture
            // (direction with start_i, data and key HOLD edges later).
            if (n > HOLD) begin
                key_i = ~key_values[vector_index];
                data_i = 128'h0123456789abcdef0123456789abcdef ^ 128'(n);
            end
            decrypt_i = !inverse_mode;
            start_i = (n == 1 || n == KEY_LAT || n == KEY_LAT + 1 || n == KEY_LAT + 2 ||
                       n == LAT - 1 || n == LAT);
            tick();
            if (n < LAT) begin
                check({busy_o, done_o} === 2'b10, "BUSY/no early DONE");
                check(data_o === previous_result, "output stable during operation");
            end else begin
                check({busy_o, done_o} === 2'b01, "publication at E<LAT>");
                check(data_o === expected_result, "official encrypt/decrypt KAT");
                check(cycle-accepted_cycle == LAT, "exact latency in cycles");
            end
        end
        completed++;
    endtask

    task automatic idle_check(input int cycles_to_check);
        logic [127:0] held_result;
        held_result = data_o;
        repeat (cycles_to_check) begin
            @(negedge clk); start_i = 0; key_i = ~key_i; data_i = ~data_i;
            tick();
            check({busy_o, done_o} === 0, "done pulse; no queued busy START");
            check(data_o === held_result, "stable result until completion/reset");
        end
    endtask

    initial begin
        // NIST AES_Core128.pdf: four distinct blocks with the A.1 key.
        plain[0] = 128'h6bc1bee22e409f96e93d7e117393172a;
        plain[1] = 128'hae2d8a571e03ac9c9eb76fac45af8e51;
        plain[2] = 128'h30c81c46a35ce411e5fbc1191a0a52ef;
        plain[3] = 128'hf69f2445df4f9b17ad2b417be66c3710;
        cipher[0] = 128'h3ad77bb40d7a3660a89ecaf32466ef97;
        cipher[1] = 128'hf5d3d58503b9699de785895a96fdbaaf;
        cipher[2] = 128'h43b1cd7f598ece23881b00e3ed030688;
        cipher[3] = 128'h7b0c785e27e8ad3f8223207104725dd4;
        for (int n = 0; n < 4; n++) key_values[n] = 128'h2b7e151628aed2a6abf7158809cf4f3c;
        // FIPS 197 (2001) Appendix C.1, different key and byte-distinct input.
        key_values[4] = 128'h000102030405060708090a0b0c0d0e0f;
        plain[4] = 128'h00112233445566778899aabbccddeeff;
        cipher[4] = 128'h69c4e0d86a7b0430d8cdb78070b4c55a;

        reset_now();
        // Consecutive operations: next start sample on the first idle edge E<LAT+1>.
        for (int n = 0; n < 5; n++) begin
            run_case(n, 0);
            run_case(n, 1);
        end
        idle_check(LAT + 3);

        // Sweep reset after acceptance, every expansion step, initial ARK,
        // and each intermediate round in BOTH directions. No hierarchical peeks.
        for (int direction = 0; direction < 2; direction++)
            for (int cut = 0; cut < LAT; cut++) begin
                launch(0, 1'(direction));
                for (int n = 1; n <= cut; n++) begin
                    @(negedge clk); start_i = 0; key_i = 0; data_i = 0;
                    tick();
                    check({busy_o, done_o} === 2'b10, "operation pending before abort");
                end
                reset_now();
                idle_check(LAT + 3); // More than the full latency: no ghost result.
                run_case(4, 1'(direction)); // Recovery with a different key.
                idle_check(1);
            end
        reset_now(); // Reset after a completed result: no ghost done or change.
        idle_check(LAT + 3);
        $display("AES SEQUENTIAL CORE TEST PASS: %0d checks, %0d completed KATs, %0d reset cuts, latency=%0d cycles (round cycles=%0d, key cycles=%0d)",
                 checks, completed, 2 * LAT, LAT, aes_transforms_pkg::AES_ROUND_CYCLES, aes_transforms_pkg::AES_KEY_CYCLES);
        $finish;
    end

    initial begin
        #20_000_000;
        $fatal(1, "TIMEOUT: sequential AES core");
    end
endmodule

`default_nettype wire
