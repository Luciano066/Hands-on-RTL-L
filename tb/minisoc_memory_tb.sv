`timescale 1ns/1ps
`default_nettype none

module minisoc_memory_tb;
    logic clk = 0;
    always #5 clk = ~clk;

    logic en_i = 0, wr_en_i = 0;
    logic [9:0] addr_i = '0;
    logic [31:0] data_i = '0;
    wire [31:0] data_o;
    logic [31:0] expected [0:1023];
    logic [31:0] seed = 32'h6d5a_56a9;
    int checks = 0;

    minisoc_memory dut (.*);

    task automatic write_word(input logic [9:0] address, input logic [31:0] data);
        logic [31:0] held_read;
        @(negedge clk);
        held_read = data_o;
        en_i = 1;
        wr_en_i = 1;
        addr_i = address;
        data_i = data;
        @(posedge clk);
        #1;
        if (data_o !== held_read)
            $fatal(1, "RAM WRITE changed read output addr=%0d", address);
        expected[address] = data;
        checks++;
    endtask

    task automatic read_word(input logic [9:0] address, output logic [31:0] data);
        logic [31:0] held_read;
        @(negedge clk);
        held_read = data_o;
        en_i = 1;
        wr_en_i = 0;
        addr_i = address;
        #1;
        if (data_o !== held_read)
            $fatal(1, "RAM read output changed before rising edge addr=%0d", address);
        @(posedge clk);
        #1;
        data = data_o;
        if (data !== expected[address])
            $fatal(1, "RAM READ addr=%0d expected=%08x actual=%08x", address, expected[address], data);
        checks += 2;
    endtask

    function automatic logic [31:0] next_seed(input logic [31:0] value);
        value ^= value << 13;
        value ^= value >> 17;
        return value ^ (value << 5);
    endfunction

    initial begin : test
        logic [31:0] readback;
        logic [127:0] block_data;
        logic [9:0] address;

        read_word(10'd0, readback);
        read_word(10'd1023, readback);
        for (int i = 0; i < 1024; i++) begin
            write_word(10'(i), i[0] ? 32'h5555_5555 : 32'haaaa_aaaa);
        end
        for (int i = 1023; i >= 0; i--) read_word(10'(i), readback);

        // Fixed nonzero seed. A bijective address order exercises every word.
        for (int i = 0; i < 1024; i++) begin
            seed = next_seed(seed);
            write_word(10'(37 * i + 9), seed);
        end
        for (int block_index = 0; block_index < 256; block_index++) begin
            for (int word_index = 0; word_index < 4; word_index++) begin
                address = 10'(4 * block_index + word_index);
                read_word(address, readback);
                block_data[127 - 32 * word_index -: 32] = readback;
            end
            address = 10'(4 * block_index);
            if (block_data !== {expected[address], expected[address + 10'd1],
                                expected[address + 10'd2], expected[address + 10'd3]})
                $fatal(1, "RAM block organization mismatch B=%0d", block_index);
            checks++;
        end

        // A disabled write must hold the output and preserve memory.
        @(negedge clk);
        en_i = 0;
        wr_en_i = 1;
        addr_i = 10'd0;
        data_i = ~expected[0];
        repeat (3) begin
            @(posedge clk);
            #1;
            if (data_o !== readback) $fatal(1, "RAM output changed while disabled");
            checks++;
        end
        read_word(10'd0, readback);
        read_word(10'd1023, readback);
        $display("MEMORY TEST PASS: %0d checks, 2048 writes, all 1024 addresses, 256 blocks, seed=6d5a56a9", checks);
        $finish;
    end

    initial begin
        #60000;
        $fatal(1, "MEMORY timeout");
    end
endmodule

`default_nettype wire
