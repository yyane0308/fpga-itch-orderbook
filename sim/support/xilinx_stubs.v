// 模擬用的替身：讓 top.v 不需要 Vivado IP 與 Xilinx 元件庫就能在 Icarus Verilog 裡跑
// （整理 repo 時新增，不是上板用的檔案；實際的 IP 由 scripts/build.tcl 產生）
`timescale 1ns / 1ps

// Clocking Wizard：100 MHz → 50 MHz
module clk_wiz_0 (
    input  wire clk_in1,
    output reg  clk_out1 = 1'b0,
    output reg  locked   = 1'b0
);
    reg [2:0] n = 3'd0;
    always @(posedge clk_in1) begin
        clk_out1 <= ~clk_out1;
        if (n != 3'd7) n <= n + 1'b1;
        else           locked <= 1'b1;
    end
endmodule

// ILA：模擬時什麼都不做
module ila_0 (
    input wire        clk,
    input wire        probe0,
    input wire        probe1,
    input wire [7:0]  probe2,
    input wire        probe3,
    input wire        probe4,
    input wire        probe5,
    input wire        probe6,
    input wire        probe7,
    input wire        probe8,
    input wire [15:0] probe9
);
endmodule

// ODDR：只支援 top.v 用到的轉送時脈寫法
module ODDR #(
    parameter DDR_CLK_EDGE = "OPPOSITE_EDGE",
    parameter INIT         = 1'b0,
    parameter SRTYPE       = "SYNC"
)(
    output reg  Q = INIT,
    input  wire C,
    input  wire CE,
    input  wire D1,
    input  wire D2,
    input  wire R,
    input  wire S
);
    always @(posedge C) if (CE) Q <= D1;
    always @(negedge C) if (CE) Q <= D2;
endmodule
