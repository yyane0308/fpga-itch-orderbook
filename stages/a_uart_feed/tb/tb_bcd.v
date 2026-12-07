`timescale 1ns / 1ps
module tb_bcd;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         start = 1'b0;
    reg  [63:0] bin   = 64'd0;
    wire        busy, done;
    wire [79:0] bcd;

    bin2bcd #(.W(64), .D(20)) dut (.clk(clk), .start(start), .bin(bin),
                                   .busy(busy), .done(done), .bcd(bcd));

    reg [63:0] v;
    reg [79:0] expected;
    integer d, t;
    integer errors = 0;

    task check(input [63:0] x);
        begin
            // 參考答案：反覆取餘數
            v = x;
            expected = 0;
            for (d = 0; d < 20; d = d + 1) begin
                expected[4*d +: 4] = v % 10;
                v = v / 10;
            end

            @(negedge clk);  bin = x;  start = 1'b1;
            @(negedge clk);  start = 1'b0;
            @(posedge done); #1;

            if (bcd !== expected) begin
                errors = errors + 1;
                $display("FAIL: %0d -> %h (expected %h)", x, bcd, expected);
            end
        end
    endtask

    initial begin
        #100;
        check(64'd0);
        check(64'd1);
        check(64'd23456000000000);            // 23456 點的 PRICE9
        check(64'hFFFF_FFFF_FFFF_FFFF);       // 最大值 18446744073709551615
        for (t = 0; t < 1000; t = t + 1)
            check({$random, $random});
        if (errors == 0) $display("PASS: all 1004 conversions correct");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
