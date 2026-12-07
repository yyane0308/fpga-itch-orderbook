`timescale 1ns / 1ps

module tb_udp_tx;
    reg clk = 1'b0;
    always #10 clk = ~clk;                     // 50 MHz

    localparam [47:0] PC_MAC = 48'h00_11_22_33_44_55;
    localparam [31:0] PC_IP  = {8'd192, 8'd168, 8'd1, 8'd100};
    localparam integer N     = 5;

    // ---------- 傳送端 ----------
    reg          s_valid = 1'b0;
    wire         s_ready;
    reg  [175:0] payload = 176'd0;
    wire         txen;
    wire [1:0]   txd;

    udp_tx #(.DST_MAC(PC_MAC), .DST_IP(PC_IP)) u_tx (
        .clk(clk), .s_valid(s_valid), .s_ready(s_ready), .payload(payload),
        .txen(txen), .txd(txd)
    );

    // ---------- 接收端：假裝自己是電腦，直接接 TX 輸出 ----------
    wire [7:0]  data;
    wire        valid, sof, eof;
    rmii_rx u_rx (.clk(clk), .crs_dv(txen), .rxd(txd),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    wire [7:0]  pay_data;
    wire        pay_valid, pay_first, pkt_good, pkt_bad;
    wire [15:0] good_count, bad_count, total_count;
    udp_rx #(.MY_MAC(PC_MAC), .MY_IP(PC_IP), .MY_PORT(16'd6000)) u_udp (
        .clk(clk), .data(data), .valid(valid), .sof(sof), .eof(eof),
        .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad),
        .good_count(good_count), .bad_count(bad_count), .total_count(total_count)
    );

    // ---------- 記錄送出與收到的 payload ----------
    reg [7:0] sent [0:N*22-1];
    reg [7:0] got  [0:N*22-1];
    integer   n_got = 0;
    integer   m, j, errors = 0;

    always @(posedge clk)
        if (pay_valid) begin
            got[n_got] = pay_data;
            n_got = n_got + 1;
        end

    initial begin
        repeat (10) @(negedge clk);
        for (m = 0; m < N; m = m + 1) begin
            while (!s_ready) @(negedge clk);
            payload = {$random, $random, $random, $random, $random, $random};
            for (j = 0; j < 22; j = j + 1)
                sent[m*22 + j] = payload[175 - 8*j -: 8];
            s_valid = 1'b1;
            @(negedge clk);
            s_valid = 1'b0;
            @(negedge clk);
        end

        while (!s_ready) @(negedge clk);
        repeat (100) @(negedge clk);

        for (j = 0; j < N*22; j = j + 1)
            if (got[j] !== sent[j]) begin
                errors = errors + 1;
                if (errors <= 5) $display("FAIL byte %0d: sent %h got %h", j, sent[j], got[j]);
            end

        $display("frames: total %0d, good %0d, bad %0d; payload bytes %0d/%0d, mismatches %0d",
                 total_count, good_count, bad_count, n_got, N*22, errors);
        if (total_count == N && good_count == N && bad_count == 0 && n_got == N*22 && errors == 0)
            $display("PASS: UDP transmitter loopback correct");
        else
            $display("FAILED");
        $finish;
    end
endmodule
