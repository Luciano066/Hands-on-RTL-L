`timescale 1ns/1ps
`default_nettype none

// One outstanding transfer. Bundled data stays frozen until destination
// CONSUMPTION is acknowledged. Both resets must assert together; release may
// occur independently. Physical max-delay/skew constraints are still required.
// D-W08-CLK: while the box is empty, hold_q follows src_data_i. Its load
// enable is the empty flag alone, not valid && ready; the accepting edge
// captures the offered word and the toggle freezes it until the ACK
// returns. The destination reads hold_q only between those points.
// D-W08-GLUE: the empty flag is a flop (empty_q), so src_ready_o and the
// wide hold_q enable start at a flop. While empty no ACK toggle is in
// flight, so an accept always leaves the box full.
// D-W08-FANOUT: load_q holds copies of empty_q, one per 64 hold_q bits, so
// no single flop drives the whole data enable (DC keeps the copies: register
// merging is off).
// D-CP-R9: the same on the destination side. With the protocol invariant
// (the source toggles req_q only while empty, so a request stays put until
// it is acknowledged) dst_data_o loads exactly when guard_q is high; dload_q
// holds copies of guard_q, one per 64 dst_data_o bits, loaded with its next
// value.
// D-CP-R10: src_ready_o is the empty_q flop alone. It was
// src_rst_n && empty_q, which made the domain reset net (hundreds of loads
// behind a buffer tree) a data input of the accept logic. empty_q (and its
// load_q copies) now reset to 0 and rise on the first source edge after
// release, so the source sees READY one edge later than before and never
// during reset.
// D-W09-SYNC: empty_q and its load_q copies are computed from ack_sync_q[1],
// the second synchronizer stage. They were computed from ack_sync_q[0] (the
// next value of ack_sync_q[1]): a late-resolving first stage then reached
// 1 + COPIES flops through logic, and the copies could disagree (READY high
// while one hold_q slice does not load). Only ack_sync_q[1] leaves the
// synchronizer now; READY returns one source edge later per transfer.
module minisoc_cdc_mailbox #(parameter integer WIDTH = 32) (
    input wire src_clk, input wire src_rst_n,
    input wire src_valid_i, output wire src_ready_o,
    input wire [WIDTH-1:0] src_data_i,
    input wire dst_clk, input wire dst_rst_n,
    output logic dst_valid_o, input wire dst_ready_i,
    output logic [WIDTH-1:0] dst_data_o
);
    logic [WIDTH-1:0] hold_q;
    localparam integer COPIES = (WIDTH + 63) / 64;
    logic req_q, ack_q, empty_q;
    logic [COPIES-1:0] load_q;
    (* ASYNC_REG = "TRUE" *) logic [1:0] ack_sync_q, req_sync_q;
    logic guard_q;
    logic [COPIES-1:0] dload_q;
    // Next value of guard_q (see the destination process).
    wire guard_d = dst_valid_o ? guard_q : (req_sync_q[1] != ack_q) && !guard_q;
    wire accept = src_valid_i && src_ready_o;
    assign src_ready_o = empty_q;
    // Data flop: no reset (D-W08-RST); never read before a request toggles.
    always_ff @(posedge src_clk) begin
        for (integer i = 0; i < WIDTH; i = i + 1)
            if (load_q[i / 64]) hold_q[i] <= src_data_i[i];
    end
    always_ff @(posedge src_clk or negedge src_rst_n) begin
        if (!src_rst_n) begin
            req_q <= 0; ack_sync_q <= 0; empty_q <= 0; load_q <= '0;
        end else begin
            ack_sync_q <= {ack_sync_q[0], ack_q};
            if (accept) req_q <= ~req_q;
            empty_q <= !accept && (req_q == ack_sync_q[1]);
            load_q <= {COPIES{!accept && (req_q == ack_sync_q[1])}};
        end
    end
    // synopsys translate_off
    // D-W09-SYNC: READY only when the last request is acknowledged through
    // both synchronizer stages, and the ACK path is then quiet (no toggle
    // between the stages).
    a_empty_acked: assert property (@(posedge src_clk) disable iff (!src_rst_n)
        empty_q -> (req_q == ack_sync_q[1] && ack_sync_q[0] == ack_sync_q[1]))
        else $fatal(1, "MAILBOX: READY while a request is not fully acknowledged");
    a_load_copies: assert property (@(posedge src_clk) disable iff (!src_rst_n)
        load_q == {COPIES{empty_q}})
        else $fatal(1, "MAILBOX: load_q copies differ from empty_q");
    // synopsys translate_on
    always_ff @(posedge dst_clk or negedge dst_rst_n) begin
        if (!dst_rst_n) begin
            req_sync_q <= 0; ack_q <= 0; guard_q <= 0; dload_q <= '0;
            dst_valid_o <= 0;
        end else begin
            req_sync_q <= {req_sync_q[0], req_q};
            guard_q <= guard_d;
            dload_q <= {COPIES{guard_d}};
            if (dst_valid_o) begin
                if (dst_ready_i) begin
                    dst_valid_o <= 0;
                    ack_q <= req_sync_q[1];
                end
            end else if (req_sync_q[1] != ack_q && guard_q) dst_valid_o <= 1;
        end
    end
    // dst_data_o keeps its reset; each 64-bit part loads under its own copy.
    always_ff @(posedge dst_clk or negedge dst_rst_n) begin
        if (!dst_rst_n) dst_data_o <= 0;
        else begin
            for (integer i = 0; i < WIDTH; i = i + 1)
                if (dload_q[i / 64]) dst_data_o[i] <= hold_q[i];
        end
    end
    // synopsys translate_off
    a_dst_load_copies: assert property (@(posedge dst_clk) disable iff (!dst_rst_n)
        dload_q == {COPIES{guard_q}} &&
        (guard_q -> !dst_valid_o && req_sync_q[1] != ack_q))
        else $fatal(1, "MAILBOX: destination load copies differ from the guard");
    // synopsys translate_on
endmodule
`default_nettype wire
