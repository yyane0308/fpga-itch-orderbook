// 把所有被確認的 UDP payload 串起來算 CRC32
// cut-through：payload 先算進暫定值，封包 CRC 正確才確認，錯誤就丟棄
module payload_crc (
    input  wire        clk,
    input  wire [7:0]  pay_data,
    input  wire        pay_valid,
    input  wire        pay_first,
    input  wire        pkt_good,
    input  wire        pkt_bad,
    output reg  [31:0] committed = 32'hFFFFFFFF    // 已確認的 CRC（尚未做最後的反相）
);
    function [31:0] crc_byte(input [31:0] c, input [7:0] d);
        integer k;
        reg [31:0] x;
        begin
            x = c;
            for (k = 0; k < 8; k = k + 1)
                x = (x[0] ^ d[k]) ? ((x >> 1) ^ 32'hEDB88320) : (x >> 1);
            crc_byte = x;
        end
    endfunction

    reg  [31:0] tent = 32'hFFFFFFFF;                // 暫定值
    wire [31:0] base = pay_first ? committed : tent;

    always @(posedge clk) begin
        if (pay_valid) tent <= crc_byte(base, pay_data);
        if (pkt_good)  committed <= tent;           // 確認
        if (pkt_bad)   tent <= committed;           // 丟棄，回到上次確認的值
    end
endmodule
