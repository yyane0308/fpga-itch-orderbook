`timescale 1ns / 1ps

module tb_top;
    reg clk = 1'b0;
    always #5 clk = ~clk;                       // 100 MHz

    reg         uart_in = 1'b1;                 // 電腦 → FPGA（閒置為 1）
    wire        uart_out;                       // FPGA → 電腦
    wire [15:0] led;

    // 模擬時每個位元縮成 160 ns：RX 16 × 10 ns、TX 32 × 5 ns
    top #(.RX_CPB(16), .TX_CPB(32)) dut (
        .CLK100MHZ(clk), .UART_TXD_IN(uart_in),
        .UART_RXD_OUT(uart_out), .LED(led)
    );

    localparam integer BIT_NS = 160;
    localparam integer N      = 64;

    reg [7:0] sent [0:N-1];
    integer   i;
    integer   errors = 0;
    integer   got_n  = 0;

    function [7:0] upper(input [7:0] c);
        upper = (c >= "a" && c <= "z") ? c - 8'd32 : c;
    endfunction

    // 模擬電腦送出一個位元組，送完立刻接下一個
    task send_byte(input [7:0] b);
        integer k;
        begin
            uart_in = 1'b0;  #(BIT_NS);                 // 起始位元
            for (k = 0; k < 8; k = k + 1) begin
                uart_in = b[k];  #(BIT_NS);             // 資料位元，LSB 先
            end
            uart_in = 1'b1;  #(BIT_NS);                 // 停止位元
        end
    endtask

    // 模擬電腦接收：偵測起始位元，在每個位元中央取樣並檢查
    reg [7:0] r;
    integer   k2;
    initial begin
        forever begin
            @(negedge uart_out);
            #(BIT_NS + BIT_NS/2);
            for (k2 = 0; k2 < 8; k2 = k2 + 1) begin
                r[k2] = uart_out;  #(BIT_NS);
            end
            if (r !== upper(sent[got_n/2])) begin       // 每個字元應該出現兩次
                errors = errors + 1;
                $display("FAIL: output #%0d expected %h got %h", got_n, upper(sent[got_n/2]), r);
            end
            got_n = got_n + 1;
        end
    end

    initial begin
        for (i = 0; i < N; i = i + 1)
            sent[i] = (i < 26) ? ("a" + i) : $random;  // 前 26 個是 a〜z，之後隨機

        wait (dut.fifo_rst == 1'b0);                   // 等 FIFO 重置完成
        #2000;

        for (i = 0; i < N; i = i + 1)
            send_byte(sent[i]);                         // 連續送出，中間沒有空檔

        #(BIT_NS * 10 * 2 * N);                         // 等所有回傳送完

        if (got_n != 2 * N) begin
            errors = errors + 1;
            $display("FAIL: expected %0d output bytes, got %0d", 2 * N, got_n);
        end
        if (errors == 0) $display("PASS: %0d bytes in, %0d bytes out, all correct", N, got_n);
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
