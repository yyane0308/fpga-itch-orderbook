`timescale 1ns / 1ps

module tb_uart;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam integer CPB = 16;    // 模擬用：每個位元 16 個時脈

    reg  [7:0] tx_data  = 8'd0;
    reg        tx_start = 1'b0;
    wire       line, tx_busy;
    wire [7:0] rx_data;
    wire       rx_valid;

    // TX 輸出直接接 RX 輸入
    uart_tx #(.CLKS_PER_BIT(CPB)) u_tx (.clk(clk), .data(tx_data), .start(tx_start),
                                        .tx(line), .busy(tx_busy));
    uart_rx #(.CLKS_PER_BIT(CPB)) u_rx (.clk(clk), .rx(line),
                                        .data(rx_data), .valid(rx_valid));

    integer errors = 0;
    integer n;

    task send_and_check(input [7:0] b);
        begin
            @(negedge clk);
            tx_data  = b;
            tx_start = 1'b1;
            @(negedge clk);
            tx_start = 1'b0;
            @(posedge rx_valid);
            #1;
            if (rx_data !== b) begin
                errors = errors + 1;
                $display("FAIL: sent %h, received %h", b, rx_data);
            end else begin
                $display("ok:   sent %h, received %h", b, rx_data);
            end
            wait (!tx_busy);
        end
    endtask

    initial begin
        #100;
        send_and_check(8'h00);      // 全 0
        send_and_check(8'hFF);      // 全 1
        send_and_check(8'h55);      // 01010101
        send_and_check(8'hA5);      // 10100101
        send_and_check("H");
        send_and_check("i");
        for (n = 0; n < 20; n = n + 1)
            send_and_check($random);   // 20 個隨機位元組

        if (errors == 0) $display("PASS: all 26 bytes received correctly");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
