// 乙太網路幀檢查：CRC32、長度、目的 MAC，並計數
module eth_frame_check #(
    parameter [47:0] MY_MAC = 48'h02_00_00_00_00_02
)(
    input  wire        clk,
    input  wire [7:0]  data,
    input  wire        valid,
    input  wire        sof,
    input  wire        eof,

    output reg  [15:0] total    = 16'd0,   // 收到的幀
    output reg  [15:0] ok_count = 16'd0,   // CRC 正確
    output reg  [15:0] bad      = 16'd0,   // CRC 錯誤或太短
    output reg  [15:0] mine     = 16'd0,   // CRC 正確且目的 MAC 是自己
    output reg  [15:0] last_len = 16'd0
);
    // 乙太網路 CRC32（反射多項式 0xEDB88320），一次處理一個 byte，LSB 先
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

    reg [31:0] crc  = 32'hFFFFFFFF;
    reg [15:0] len  = 16'd0;
    reg [47:0] dmac = 48'd0;

    wire [31:0] crc_in = sof ? 32'hFFFFFFFF : crc;

    always @(posedge clk) begin
        if (valid) begin
            crc <= crc_byte(crc_in, data);
            len <= sof ? 16'd1 : len + 1'b1;
            if (sof)          dmac <= {40'd0, data};
            else if (len < 6) dmac <= {dmac[39:0], data};    // 前 6 個 byte 是目的 MAC
        end

        if (eof) begin
            total    <= total + 1'b1;
            last_len <= len;
            // 資料連同 FCS 一起算 CRC，結果必定是 0xDEBB20E3；最短幀 64 bytes
            if (len >= 16'd64 && crc == 32'hDEBB20E3) begin
                ok_count <= ok_count + 1'b1;
                if (dmac == MY_MAC) mine <= mine + 1'b1;
            end else begin
                bad <= bad + 1'b1;
            end
        end
    end
endmodule
