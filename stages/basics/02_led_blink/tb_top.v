`timescale 1ns / 1ps

module tb_top;
    reg  clk = 1'b0;
    wire led;

    // 產生 100 MHz 時脈：每 5 ns 翻轉一次，週期 10 ns
    always #5 clk = ~clk;

    // 待測電路（DUT），把 HALF_PERIOD 縮小成 10
    top #(.HALF_PERIOD(10)) dut (
        .CLK100MHZ(clk),
        .LED0(led)
    );

    // %t 以 ns 為單位顯示
    initial $timeformat(-9, 0, " ns", 0);

    // 每次 LED 變化就印出時間和間隔
    realtime last_edge = 0;
    always @(led) begin
        $display("t=%0t  LED0=%b  interval=%0t", $realtime, led, $realtime - last_edge);
        last_edge = $realtime;
    end

    // 跑 1000 ns 後結束
    initial begin
        #1000;
        $finish;
    end
endmodule
