`timescale 1ns / 1ps

module tb_eth;
    reg clk = 1'b0;
    always #10 clk = ~clk;                     // 50 MHz

    localparam STIM_FILE   = "C:/fpga/eth_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/eth_expect.mem";

    reg [3:0]  stim [0:1048575];
    reg [31:0] expv [0:3];

    reg        crs_dv = 1'b0;
    reg  [1:0] rxd    = 2'd0;

    wire [7:0]  data;
    wire        valid, sof, eof;
    wire [15:0] total, ok_count, bad, mine, last_len;

    rmii_rx u_rx (.clk(clk), .crs_dv(crs_dv), .rxd(rxd),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    eth_frame_check u_chk (.clk(clk), .data(data), .valid(valid), .sof(sof), .eof(eof),
                           .total(total), .ok_count(ok_count), .bad(bad), .mine(mine),
                           .last_len(last_len));

    integer i, n;

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);

        // 找出測資長度（讀到 x 為止）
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

        $display("frames: total %0d/%0d, ok %0d/%0d, bad %0d/%0d, to-my-MAC %0d/%0d",
                 total, expv[0], ok_count, expv[1], bad, expv[2], mine, expv[3]);
        if (total == expv[0] && ok_count == expv[1] && bad == expv[2] && mine == expv[3])
            $display("PASS: RMII receiver and CRC32 match Python (zlib)");
        else
            $display("FAILED");
        $finish;
    end
endmodule
