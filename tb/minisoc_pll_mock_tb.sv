`timescale 1ps/1ps
`default_nettype none

module minisoc_pll_mock_tb;
    localparam time REF_PERIOD = 500;
    logic clk;
    logic rst_n = 1;
    logic pll_enable_i = 0;
    logic [1:0] pll_div_sel_i = 0;
    wire sys_clk;
    wire locked_o;
    integer checks, rising_edges, falling_edges;
    time high_start, high_expected;
    time first_wait, lock_wait, previous_request;

    initial begin
        clk = 0;
        forever #(REF_PERIOD/2) clk = ~clk;
    end

    minisoc_pll_mock #(.LOCK_SEED(16'hace1), .LOCK_MIN_CYCLES(4)) dut (.*);

    task automatic check(input logic condition, input string what);
        if (condition !== 1'b1) $fatal(1, "%0t ps: %s", $time, what);
        checks++;
    endtask

    // Check every pulse, including the final one during reset/reconfigure.
    initial begin
        forever begin
            @(posedge sys_clk);
            if ($time != 0) begin
                check(locked_o && pll_enable_i, "unexpected output rising edge");
                high_start = $time;
                high_expected = (REF_PERIOD << pll_div_sel_i) / 2;
                rising_edges++;
            end
        end
    end

    initial begin
        forever begin
            @(negedge sys_clk);
            if (rising_edges > falling_edges) begin
                check($time-high_start == high_expected, "truncated or extended high pulse");
                falling_edges++;
            end
        end
    end

    task automatic expect_stopped;
        integer edges_before;
        edges_before = rising_edges;
        #5500;
        check(locked_o === 0, "lock must be low after stop");
        check(sys_clk === 0 && rising_edges == edges_before, "clock must stop without extra rising edges");
        check(rising_edges == falling_edges, "every started high pulse completed");
    endtask

    task automatic enable_and_wait(input logic [1:0] divisor, output time latency);
        time first_sample;
        integer edges_before;
        @(posedge clk);
        #100;
        pll_div_sel_i = divisor;
        pll_enable_i = 1;
        edges_before = rising_edges;
        @(negedge clk);
        first_sample = $time;
        #1;
        check(locked_o === 0, "acquisition starts with lock low");
        @(posedge locked_o);
        latency = $time-first_sample;
        check(latency >= 4*REF_PERIOD && latency <= 11*REF_PERIOD, "seeded lock latency range");
        check(latency % REF_PERIOD == 0, "lock occurs on a reference falling edge");
        check(rising_edges == edges_before, "clock remained blocked during acquisition");
    endtask

    task automatic check_period(input logic [1:0] divisor);
        time expected, prev_rise;
        expected = REF_PERIOD << divisor;
        @(posedge sys_clk);
        prev_rise = $time;
        repeat (4) begin
            @(posedge sys_clk);
            check($time-prev_rise == expected, $sformatf("period for /%0d", 1 << divisor));
            prev_rise = $time;
        end
    endtask

    initial begin
        #300000;
        $fatal(1, "PLL mock watchdog");
    end

    initial begin
        checks = 0;
        rising_edges = 0;
        falling_edges = 0;
        #10;
        rst_n = 0;
        expect_stopped();
        rst_n = 1;
        expect_stopped();

        // Disable during high for all four divisors and verify exact widths.
        for (int i = 0; i < 4; i++) begin
            enable_and_wait(2'(i), lock_wait);
            if (i == 0) begin
                first_wait = lock_wait;
                check(first_wait == 5*REF_PERIOD, "first delay matches default seed");
            end else if (i == 1) check(lock_wait != first_wait, "LFSR advances across starts");
            check_period(2'(i));
            #125;
            pll_enable_i = 0;
            expect_stopped();
        end

        // Change /8 to /1 midway through a long high pulse. Check old pulse
        // width independently, then exact new periods after a fresh lock.
        enable_and_wait(2'd3, lock_wait);
        check_period(2'd3);
        #675;
        pll_div_sel_i = 0;
        @(negedge locked_o);
        #1;
        check(sys_clk === 1, "relock may drain the preceding high pulse");
        check(locked_o === 0, "a divisor change drops lock");
        @(negedge sys_clk);
        @(posedge locked_o);
        check_period(2'd0);

        // Reset /1 in the low phase, before the upcoming reference rise.
        @(negedge sys_clk);
        #125;
        rst_n = 0;
        expect_stopped();
        rst_n = 1;
        pll_enable_i = 0;
        enable_and_wait(2'd3, lock_wait);
        check(lock_wait == first_wait, "global reset replays the seeded delay");
        check_period(2'd3);
        #675;
        rst_n = 0;
        #1;
        check(locked_o === 0 && sys_clk === 1, "reset drops lock while old pulse drains");
        expect_stopped();
        pll_enable_i = 0;
        rst_n = 1;

        // Reset during acquisition. A subsequent enable begins a fresh wait.
        @(posedge clk);
        #100;
        pll_enable_i = 1;
        @(negedge clk);
        repeat (2) @(negedge clk);
        #125;
        check(locked_o === 0, "reset cut occurs before lock");
        rst_n = 0;
        expect_stopped();
        pll_enable_i = 0;
        rst_n = 1;
        enable_and_wait(2'd2, lock_wait);
        check(lock_wait == first_wait, "acquisition reset returns to seed");
        check_period(2'd2);

        // Disable while divided output is low and cancel a later acquisition.
        @(negedge sys_clk);
        #125;
        pll_enable_i = 0;
        expect_stopped();
        @(posedge clk);
        #100;
        pll_enable_i = 1;
        @(negedge clk);
        previous_request = $time;
        #125;
        pll_div_sel_i = 2'd1;
        @(posedge locked_o);
        check($time-previous_request >= 6*REF_PERIOD, "divisor change restarts acquisition");
        check_period(2'd1);
        #125;
        pll_enable_i = 0;
        expect_stopped();
        $display("PLL MOCK TEST PASS: %0d checks, %0d full pulses, periods=500/1000/2000/4000 ps",
                 checks, falling_edges);
        $finish;
    end
endmodule

`default_nettype wire
