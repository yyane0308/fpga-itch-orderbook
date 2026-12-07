`timescale 1ns / 1ps

module tb_debounce;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg  din = 1'b0;
    wire dout;
    debounce #(.STABLE_CYCLES(20)) dut (.clk(clk), .din(din), .dout(dout));

    // 計算 dout 的上升沿次數
    integer rises = 0;
    reg dout_d = 1'b0;
    always @(posedge clk) begin
        dout_d <= dout;
        if (dout & ~dout_d) rises = rises + 1;
    end

    // 模擬彈跳：抖 5 次（每次只撐 2〜3 個時脈），最後穩定 50 個時脈
    task bounce_to(input v);
        integer k;
        begin
            for (k = 0; k < 5; k = k + 1) begin
                din = v;  #30;
                din = ~v; #20;
            end
            din = v;
            #500;
        end
    endtask

    initial begin
        #100;
        bounce_to(1);   // 第一次按下
        bounce_to(0);   // 放開
        bounce_to(1);   // 第二次按下
        bounce_to(0);   // 放開

        if (rises == 2) $display("PASS: 2 presses -> 2 rising edges");
        else            $display("FAIL: expected 2 rising edges, got %0d", rises);
        $finish;
    end
endmodule
