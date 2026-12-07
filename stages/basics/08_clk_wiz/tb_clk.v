`timescale 1ns / 1ps

module tb_clk;
    reg clk_in = 1'b0;
    always #5 clk_in = ~clk_in;          // 100 MHz 輸入

    wire clk100, clk50, clk200, locked;
    clk_wiz_0 dut (.clk_in1(clk_in), .clk_out1(clk100), .clk_out2(clk50),
                   .clk_out3(clk200), .locked(locked));

    realtime t1, t2, p100, p50, p200;

    initial begin
        wait (locked);
        $display("MMCM locked at %0t ns", $realtime);

        @(posedge clk100); t1 = $realtime; @(posedge clk100); t2 = $realtime; p100 = t2 - t1;
        @(posedge clk50);  t1 = $realtime; @(posedge clk50);  t2 = $realtime; p50  = t2 - t1;
        @(posedge clk200); t1 = $realtime; @(posedge clk200); t2 = $realtime; p200 = t2 - t1;

        $display("clk_out1 period = %0.3f ns (expect 10.000)", p100);
        $display("clk_out2 period = %0.3f ns (expect 20.000)", p50);
        $display("clk_out3 period = %0.3f ns (expect  5.000)", p200);

        if (p100 > 9.99 && p100 < 10.01 && p50 > 19.99 && p50 < 20.01 && p200 > 4.99 && p200 < 5.01)
            $display("PASS: all clock periods correct");
        else
            $display("FAIL: clock period mismatch");
        $finish;
    end
endmodule
