// 整個 top.v 的系統模擬：RMII 進 → order book → BBO 雜湊、延遲計數器、回報封包數
// 測資沿用 make_mold_stim.py 產生的 mold_stim.mem / mold_expect.mem（跟 tb_mold.v 同一組）
// 用 SAF=0 / SAF=1 各跑一次，對應板子上的 SW1（cut-through / store-and-forward）
// （整理 repo 時新增：原本只有上板驗證會跑到 top.v 的變動偵測、合併與延遲量測）
`timescale 1ns / 1ps

module tb_system;
    parameter SAF = 0;

    reg clk100 = 1'b0;
    always #5 clk100 = ~clk100;                // 100 MHz

    localparam STIM_FILE   = "mold_stim.mem";
    localparam EXPECT_FILE = "mold_expect.mem";

    reg [3:0]  stim [0:2097151];
    reg [31:0] expv [0:2];

    reg        crs_dv = 1'b0;
    reg  [1:0] rxd    = 2'd0;

    wire        refclk, rstn, txen;
    wire [1:0]  txd;
    wire [6:0]  seg;
    wire        dp;
    wire [7:0]  an;
    wire [15:0] led;

    top dut (
        .CLK100MHZ(clk100), .SW0(1'b0), .SW1(SAF ? 1'b1 : 1'b0),
        .ETH_REFCLK(refclk), .ETH_RSTN(rstn),
        .ETH_CRSDV(crs_dv), .ETH_RXD(rxd), .ETH_TXEN(txen), .ETH_TXD(txd),
        .SEG(seg), .DP(dp), .AN(an), .LED(led)
    );

    wire clk = dut.clk50;

    // 數一數實際從 TXEN 送出幾個封包
    integer tx_frames = 0;
    reg     txen_d = 1'b0;
    always @(posedge clk) begin
        txen_d <= txen;
        if (txen && !txen_d) tx_frames = tx_frames + 1;
    end

    integer i, n;

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        n = 0;
        while (stim[n] !== 4'bxxxx) n = n + 1;
        if (SAF) $display("mode: store-and-forward, stimulus: %0d cycles", n);
        else     $display("mode: cut-through, stimulus: %0d cycles", n);

        wait (dut.locked);
        repeat (20) @(negedge clk);

        for (i = 0; i < n; i = i + 1) begin
            @(negedge clk);
            crs_dv = stim[i][2];
            rxd    = stim[i][1:0];
        end
        @(negedge clk);
        crs_dv = 1'b0;
        rxd    = 2'd0;
        repeat (3000) @(negedge clk);          // 等最後的回報封包送完

        $display("ITCH messages: %0d/%0d, length errors %0d, MoldUDP64 gaps %0d/%0d, UDP CRC errors %0d",
                 dut.msg_count, expv[0], dut.len_err, dut.gap_count, expv[1], dut.bad_count);
        $display("BBO hash: %08X (expected %08X)", ~dut.hash, expv[2]);
        $display("reports sent: %0d (TXEN frames %0d), conflated: %0d",
                 dut.tx_count, tx_frames, dut.conflated);
        $display("latency (last byte -> TXEN): min %0d cycles, max %0d cycles",
                 dut.lat_min, dut.lat_max);

        if (dut.msg_count == expv[0] && dut.len_err == 0 && dut.gap_count == expv[1] &&
            dut.bad_count == 0 && ~dut.hash == expv[2] &&
            dut.tx_count != 0 && dut.tx_count == tx_frames && !dut.pend &&
            (SAF != 0 || dut.lat_min == 16'd11))
            $display("PASS: full system matches Python reference");
        else
            $display("FAILED");
        $finish;
    end
endmodule
