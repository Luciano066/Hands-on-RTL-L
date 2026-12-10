module w07_ram_contract (
    input wire en_i, wr_en_i,
    input wire [9:0] addr_i,
    input wire [31:0] data_i,
    input wire [31:0] read_word,
    output wire bad
);
    wire [1:0] rd_en;
    wire [9:0] rd_addr [0:1], wr_addr [0:1];
    wire [31:0] wr_en [0:1], wr_data [0:1];
    wire read_expected = en_i && !wr_en_i;
    wire write_expected = en_i && wr_en_i;
    wire [1:0] differs;
    wire mask_en;
    wire [31:0] mask_d, visible_read;

    gold_ram_port gold (
        .en_i(en_i), .wr_en_i(wr_en_i), .addr_i(addr_i), .data_i(data_i),
        .rd_en(rd_en[0]), .rd_addr(rd_addr[0]), .wr_en(wr_en[0]),
        .wr_addr(wr_addr[0]), .wr_data(wr_data[0])
    );
    gate_ram_port gate (
        .en_i(en_i), .wr_en_i(wr_en_i), .addr_i(addr_i), .data_i(data_i),
        .rd_en(rd_en[1]), .rd_addr(rd_addr[1]), .wr_en(wr_en[1]),
        .wr_addr(wr_addr[1]), .wr_data(wr_data[1]),
        .mask_q(32'b0), .read_word(read_word), .mask_en(mask_en),
        .mask_d(mask_d), .visible_read(visible_read)
    );
    for (genvar i = 0; i < 2; i = i + 1) begin : check_ports
        assign differs[i] = (rd_en[i] !== read_expected) ||
                            (wr_en[i] !== {32{write_expected}}) ||
                            (read_expected && (rd_addr[i] !== addr_i)) ||
                            (write_expected && ((wr_addr[i] !== addr_i) || (wr_data[i] !== data_i)));
    end
    assign bad = (|differs) || (mask_en !== read_expected) ||
                 (read_expected && (mask_d !== 32'b0)) ||
                 (visible_read !== read_word);
endmodule
