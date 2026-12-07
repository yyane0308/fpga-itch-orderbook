`timescale 1ns / 1ps

module tb_lock;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg p_u = 0, p_l = 0, p_r = 0, p_d = 0, p_c = 0;
    wire       unlocked, failed;
    wire [3:0] progress;

    lock_fsm dut (.clk(clk),
                  .p_u(p_u), .p_l(p_l), .p_r(p_r), .p_d(p_d), .p_c(p_c),
                  .unlocked(unlocked), .failed(failed), .progress(progress));

    localparam U = 0, L = 1, R = 2, D = 3, C = 4;
    integer errors = 0;

    // 送出一個時脈寬的按鍵脈衝
    task press(input [2:0] k);
        begin
            @(negedge clk);
            case (k)
                0: p_u = 1'b1;
                1: p_l = 1'b1;
                2: p_r = 1'b1;
                3: p_d = 1'b1;
                4: p_c = 1'b1;
            endcase
            @(negedge clk);
            {p_u, p_l, p_r, p_d, p_c} = 5'b00000;
            #20;
        end
    endtask

    // 檢查目前狀態是否符合預期
    task check(input exp_open, input exp_fail, input [8*24-1:0] name);
        begin
            if (unlocked !== exp_open || failed !== exp_fail) begin
                errors = errors + 1;
                $display("FAIL: %0s  unlocked=%b failed=%b", name, unlocked, failed);
            end else begin
                $display("ok:   %0s", name);
            end
        end
    endtask

    initial begin
        #20;
        press(U); press(L); press(R); press(D);
        check(1, 0, "correct code");

        press(U);
        check(1, 0, "stay open");

        press(C);
        check(0, 0, "relock");

        press(U); press(R);
        check(0, 1, "wrong 2nd key");

        press(L); press(R); press(D);
        check(0, 1, "stay failed");
        press(C); press(U); press(L); press(R); press(D);
        check(1, 0, "retry correct");

        press(C); press(U); press(L);
        check(0, 0, "partial code");

        if (errors == 0) $display("PASS: all lock tests correct");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
