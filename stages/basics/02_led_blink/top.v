module top #(
    parameter integer HALF_PERIOD = 50_000_000  // 上板用：100 MHz 下 0.5 秒
)(
    input  wire CLK100MHZ,
    output reg  LED0
);
    reg [25:0] cnt = 26'd0;
    initial LED0 = 1'b0;

    always @(posedge CLK100MHZ) begin
        if (cnt == HALF_PERIOD - 1) begin
            cnt  <= 26'd0;
            LED0 <= ~LED0;
        end else begin
            cnt  <= cnt + 1'b1;
        end
    end
endmodule
