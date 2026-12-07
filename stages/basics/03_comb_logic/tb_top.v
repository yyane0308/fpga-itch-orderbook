`timescale 1ns / 1ps

module tb_top;
    reg  [15:0] sw;
    wire [15:0] led;
    reg  [15:0] expected;
    integer i;
    integer errors = 0;

    top dut (.SW(sw), .LED(led));

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin
            sw = {i[9:8], 6'd0, i[7:0]};   // i[9:8] 當模式，i[7:0] 當 B 和 A
            #10;

            // 參考模型：用最直接的寫法算出正確答案
            case (sw[15:14])
                2'b00: expected = sw[3:0] + sw[7:4];
                2'b01: expected = 16'd1 << sw[2:0];
                2'b10: expected = sw[3:0] & sw[7:4];
                2'b11: expected = sw[3:0] ^ sw[7:4];
            endcase

            if (led !== expected) begin
                errors = errors + 1;
                $display("FAIL: sel=%b A=%0d B=%0d  led=%h expected=%h",
                         sw[15:14], sw[3:0], sw[7:4], led, expected);
            end
        end

        if (errors == 0) $display("PASS: all 1024 cases correct");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
