`timescale 1ps/1ps
`default_nettype none

module pll_phase_tb;
    localparam integer T = 500;
    reg clk = 0;
    reg rst_n = 1;
    reg en = 0;
    reg [1:0] div_sel = 0;
    wire sys_clk, locked;
    time previous_ref_fall = 0;
    time f0, rise1, fall1, rise2, drain_fall, enable_ref, reset_rise;
    integer n, index;

    minisoc_pll_mock dut (.clk(clk), .rst_n(rst_n), .pll_enable_i(en),
        .pll_div_sel_i(div_sel), .sys_clk(sys_clk), .locked_o(locked));
    always #(T/2) clk = ~clk;
    always @(negedge clk) previous_ref_fall = $time;

    initial begin
        $display("T=%0d ps; times relative to the reference falling edge that asserts LOCKED", T);
        for (index=0; index<4; index=index+1) begin
            n = 1 << index;
            #1 rst_n = 0;
            en = 0;
            div_sel = index[1:0];
            repeat (10) @(negedge clk);
            #1;
            if (locked || sys_clk) $fatal(1, "reset did not park /%0d", n);
            enable_ref = previous_ref_fall;
            rst_n = 1;
            en = 1;
            @(posedge locked) f0 = $time;
            if (f0 != previous_ref_fall || sys_clk)
                $fatal(1, "unexpected LOCKED edge /%0d", n);
            // Default reset seed ace1 supplies 1 extra cycle on top of 4;
            // the first falling edge after enable only starts acquisition.
            if (f0-enable_ref != 6*T) $fatal(1, "unexpected initial lock wait /%0d", n);
            @(posedge sys_clk) rise1 = $time;
            @(negedge sys_clk) fall1 = $time;
            @(posedge sys_clk) rise2 = $time;
            if (rise1-f0 != (n == 1 ? T/2 : T) ||
                fall1-rise1 != n*T/2 || rise2-rise1 != n*T)
                $fatal(1, "phase error /%0d", n);
            #1 en = 0;
            @(negedge sys_clk) drain_fall = $time;
            if (drain_fall-rise2 != n*T/2)
                $fatal(1, "disable truncated high pulse /%0d", n);
            repeat (2*n) begin
                @(posedge clk);
                #1;
                if (sys_clk || locked) $fatal(1, "clock or lock not parked /%0d", n);
            end
            $display("/%0d rise1=%0d fall1=%0d rise2=%0d period=%0d drain_high=%0d ps",
                     n, rise1-f0, fall1-f0, rise2-f0, rise2-rise1, drain_fall-rise2);

            en = 1;
            @(posedge locked);
            @(posedge sys_clk) reset_rise = $time;
            #1 rst_n = 0;
            #1;
            if (locked || !sys_clk) $fatal(1, "unexpected reset assertion /%0d", n);
            @(negedge sys_clk) drain_fall = $time;
            if (drain_fall-reset_rise != n*T/2)
                $fatal(1, "reset truncated high pulse /%0d", n);
            repeat (2*n) begin
                @(posedge clk);
                #1;
                if (sys_clk || locked) $fatal(1, "reset did not park /%0d", n);
            end
            $display("/%0d reset drops LOCKED asynchronously and drains %0d ps high",
                     n, drain_fall-reset_rise);
            #1 rst_n = 1;
        end
        $display("PASS");
        $finish;
    end
    initial #200000 $fatal(1, "timeout");
endmodule

`default_nettype wire
