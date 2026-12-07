`timescale 1ns / 1ps

module tb_bcd;
    reg  [3:0] a1, a0, b1, b0;
    wire [3:0] s2, s1, s0;
    wire       err;
    integer A, B, got;
    integer errors = 0;

    bcd_add2 dut (.a1(a1), .a0(a0), .b1(b1), .b0(b0),
                  .s2(s2), .s1(s1), .s0(s0), .err(err));

    initial begin
        for (A = 0; A < 100; A = A + 1)
            for (B = 0; B < 100; B = B + 1) begin
                a1 = A / 10;  a0 = A % 10;
                b1 = B / 10;  b0 = B % 10;
                #1;
                got = s2 * 100 + s1 * 10 + s0;
                if (err || got != A + B) begin
                    errors = errors + 1;
                    $display("FAIL: %0d + %0d -> %0d%0d%0d (err=%b)", A, B, s2, s1, s0, err);
                end
            end

        if (errors == 0) $display("PASS: all 10000 cases correct");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
