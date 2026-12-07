`timescale 1ns / 1ps

module tb_udp;
    reg clk = 1'b0;
    always #10 clk = ~clk;                     // 50 MHz
    localparam STIM_FILE   = "C:/fpga/udp_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/udp_expect.mem";

    reg [3:0]  stim [0:2097151];
    reg [31:0] expv [0:3];

    reg        crs_dv = 1'b0;
    reg  [1:0] rxd    = 2'd0;

    wire [7:0]  data;
    wire        valid, sof, eof;
    rmii_rx u_rx (.clk(clk), .crs_dv(crs_dv), .rxd(rxd),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    wire [7:0]  pay_data;
    wire        pay_valid, pay_first, pkt_good, pkt_bad;
    wire [15:0] good_count, bad_count, total_count;
    udp_rx u_udp (.clk(clk), .data(data), .valid(valid), .sof(sof), .eof(eof),
                  .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                  .pkt_good(pkt_good), .pkt_bad(pkt_bad),
                  .good_count(good_count), .bad_count(bad_count), .total_count(total_count));

    wire [31:0] committed;
    payload_crc u_pcrc (.clk(clk), .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                        .pkt_good(pkt_good), .pkt_bad(pkt_bad), .committed(committed));

    integer i, n;

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        n = 0;
        while (stim[n] !== 4'bxxxx) n = n + 1;
        $display("stimulus: %0d cycles", n);

        for (i = 0; i < n; i = i + 1) begin
            @(negedge clk);
            crs_dv = stim[i][2];
            rxd    = stim[i][1:0];
        end
        @(negedge clk);
        crs_dv = 1'b0;
        rxd    = 2'd0;
        repeat (10) @(negedge clk);

        $display("packets: good %0d/%0d, bad %0d/%0d, total frames %0d/%0d",
                 good_count, expv[0], bad_count, expv[1], total_count, expv[2]);
        $display("payload CRC32: %08X (expected %08X)", ~committed, expv[3]);
        if (good_count == expv[0] && bad_count == expv[1] && total_count == expv[2] && ~committed == expv[3])
            $display("PASS: UDP receiver matches Python");
        else
            $display("FAILED");
        $finish;
    end
endmodule
