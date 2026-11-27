`timescale 1ns/1ps
`default_nettype none

module minisoc_mem_owner_tb;
    logic clk = 0, mem_clk = 0, sys_clk = 0;
    logic run_mem = 1, run_aes = 1;
    always #5 clk = ~clk;
    always #7 if (run_mem) mem_clk = ~mem_clk;
    always #11 if (run_aes) sys_clk = ~sys_clk;

    logic rst_n = 1, select_aes_i = 0;
    wire aes_granted_o, aes_parked_o, mem_granted_o;
    logic [9:0] mem_addr_i = '0, aes_addr_i = '0;
    logic [31:0] mem_data_i = '0, aes_data_i = '0;
    wire [31:0] mem_data_o, aes_data_o;
    logic mem_wr_en_i = 0, aes_en_i = 0, aes_wr_en_i = 0;
    wire ram_clk_o, ram_en_o, ram_wr_en_o;
    wire [9:0] ram_addr_o;
    wire [31:0] ram_data_o, ram_data_i;
    int checks = 0, clock_pulses = 0, exclusivity_checks = 0;
    realtime high_started, high_minimum;
    bit pulse_active = 0;

    minisoc_mem_owner dut (.*);
    minisoc_memory memory (
        .clk(ram_clk_o), .en_i(ram_en_o), .wr_en_i(ram_wr_en_o),
        .addr_i(ram_addr_o), .data_i(ram_data_o), .data_o(ram_data_i)
    );

    // Internal assertions supplement the end-to-end checks through each port.
    always @(posedge clk or posedge ram_clk_o or negedge ram_clk_o) begin
        if (rst_n) begin
            if (dut.mem_gate_q && dut.aes_gate_q) $fatal(1, "RAM gates overlap");
            if (mem_granted_o && aes_granted_o) $fatal(1, "RAM grants overlap");
            if (aes_parked_o && (dut.aes_gate_q || dut.aes_request_q))
                $fatal(1, "AES incorrectly advertised as parked");
            exclusivity_checks++;
        end
    end

    always @(posedge ram_clk_o) begin
        if (rst_n) begin
            high_started = $realtime;
            high_minimum = dut.aes_gate_q ? 11.0 : 7.0;
            pulse_active = 1;
        end
    end

    always @(negedge ram_clk_o) begin
        if (rst_n && pulse_active) begin
            if (($realtime - high_started) < high_minimum)
                $fatal(1, "RAM clock high pulse shortened outside reset");
            clock_pulses++;
        end
        pulse_active = 0;
    end

    task automatic check(input logic ok, input string label_text);
        if (ok !== 1'b1) $fatal(1, "OWNERSHIP %s", label_text);
        checks++;
    endtask

    task automatic select_owner(input bit aes);
        @(negedge clk);
        select_aes_i = aes;
    endtask

    task automatic wait_owner(input bit aes);
        for (int i = 0; i < 30; i++) begin
            @(posedge clk);
            #1;
            if (aes_granted_o == aes && mem_granted_o == !aes) begin
                check(aes_parked_o == !aes, "parked indication at steady grant");
                return;
            end
        end
        $fatal(1, "OWNERSHIP failed to grant AES=%0b", aes);
    endtask

    task automatic mem_write(input logic [9:0] address, input logic [31:0] value);
        @(negedge mem_clk);
        mem_addr_i = address;
        mem_data_i = value;
        mem_wr_en_i = 1;
        @(negedge mem_clk);
        mem_wr_en_i = 0;
    endtask

    task automatic mem_read(input logic [9:0] address, input logic [31:0] value);
        @(negedge mem_clk);
        mem_addr_i = address;
        @(posedge mem_clk);
        #1;
        check(mem_data_o === value, $sformatf("external read at %0d expected %08x got %08x",
                                              address, value, mem_data_o));
    endtask

    task automatic aes_write(input logic [9:0] address, input logic [31:0] value);
        @(negedge sys_clk);
        aes_addr_i = address;
        aes_data_i = value;
        aes_en_i = 1;
        aes_wr_en_i = 1;
        @(negedge sys_clk);
        aes_en_i = 0;
        aes_wr_en_i = 0;
    endtask

    task automatic aes_read(input logic [9:0] address, input logic [31:0] value);
        @(negedge sys_clk);
        aes_addr_i = address;
        aes_en_i = 1;
        @(posedge sys_clk);
        #1;
        check(aes_data_o === value, $sformatf("AES read at %0d expected %08x got %08x",
                                              address, value, aes_data_o));
        @(negedge sys_clk);
        aes_en_i = 0;
    endtask

    initial begin : test
        #1 rst_n = 0;
        #39 rst_n = 1;
        wait_owner(0);
        mem_write(10'd0, 32'hdead_beef);
        mem_write(10'd4, 32'h0123_4567);
        mem_write(10'd1023, 32'h7654_3210);
        aes_write(10'd4, 32'hbaad_f00d); // Block unowned AES writes.
        mem_read(10'd4, 32'h0123_4567);
        check(aes_data_o === 32'b0, "nonowner AES read data masked");

        // Closing an external source parked high needs a falling edge.
        @(posedge mem_clk);
        #1 run_mem = 0;
        select_owner(1);
        repeat (20) @(posedge clk);
        #1;
        check(!aes_granted_o && !mem_granted_o && aes_parked_o,
              "wait for stalled external close acknowledgement");
        check(ram_clk_o === 1'b1, "no asynchronous truncation on handoff");
        run_mem = 1;
        wait_owner(1);
        mem_write(10'd4, 32'hbad0_dead); // Block unowned external writes.
        check(mem_data_o === 32'b0, "nonowner external read data masked");
        aes_read(10'd4, 32'h0123_4567);
        aes_read(10'd1023, 32'h7654_3210);
        aes_write(10'd4, 32'h89ab_cdef);

        // Conversely, stopping sys_clk low can stall release of AES ownership.
        @(negedge sys_clk);
        #1 run_aes = 0;
        select_owner(0);
        repeat (20) @(posedge clk);
        #1;
        check(!aes_granted_o && !mem_granted_o && !aes_parked_o,
              "cannot grant external or park AES before close acknowledgement");
        check(ram_clk_o === 1'b0, "stopped source does not alternate RAM clock");
        run_aes = 1;
        wait_owner(0);
        mem_read(10'd4, 32'h89ab_cdef);

        // Occupied opening request survives a target clock pause and reversal.
        @(negedge sys_clk);
        #1 run_aes = 0;
        select_owner(1);
        repeat (20) @(posedge clk);
        #1;
        check(!aes_granted_o && !mem_granted_o && !aes_parked_o,
              "pending AES open must inhibit clock parking");
        select_owner(0);
        run_aes = 1;
        wait_owner(0);
        mem_read(10'd0, 32'hdead_beef);

        select_owner(1);
        wait_owner(1);
        aes_write(10'd1023, 32'hfedc_ba98);
        @(posedge sys_clk);
        #1 rst_n = 0;
        #1;
        check(!ram_en_o && !aes_granted_o && !mem_granted_o,
              "global reset masks RAM accesses from both sides");
        select_aes_i = 0;
        #37 rst_n = 1;
        wait_owner(0);
        mem_read(10'd0, 32'hdead_beef);
        mem_read(10'd4, 32'h89ab_cdef);
        mem_read(10'd1023, 32'hfedc_ba98);
        check(clock_pulses > 30, "monitored full gated clock pulses");
        $display("OWNERSHIP TEST PASS: %0d scenario checks, %0d clock pulses, %0d exclusivity samples",
                 checks, clock_pulses, exclusivity_checks);
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "OWNERSHIP timeout");
    end
endmodule

`default_nettype wire
