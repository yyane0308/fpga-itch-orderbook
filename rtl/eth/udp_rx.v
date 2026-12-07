// 乙太網路 / IPv4 / UDP 接收：檢查標頭，cut-through 輸出 UDP payload
// 封包結束時才知道 CRC 對不對：pkt_good / pkt_bad
module udp_rx #(
    parameter [47:0] MY_MAC  = 48'h02_00_00_00_00_02,
    parameter [31:0] MY_IP   = {8'd192, 8'd168, 8'd1, 8'd250},
    parameter [15:0] MY_PORT = 16'd5000
)(
    input  wire        clk,
    input  wire [7:0]  data,
    input  wire        valid,
    input  wire        sof,
    input  wire        eof,

    output reg  [7:0]  pay_data  = 8'd0,    // UDP payload（cut-through）
    output reg         pay_valid = 1'b0,
    output reg         pay_first = 1'b0,    // payload 第一個 byte
    output reg         pkt_good  = 1'b0,    // 封包結束：標頭符合且 CRC 正確
    output reg         pkt_bad   = 1'b0,    // 封包結束：標頭符合但 CRC 錯誤

    output reg  [15:0] good_count  = 16'd0,
    output reg  [15:0] bad_count   = 16'd0,
    output reg  [15:0] total_count = 16'd0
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

    reg [31:0] crc    = 32'hFFFFFFFF;
    reg [10:0] idx    = 11'd0;          // 下一個 byte 的編號
    reg        hdr_ok = 1'b0;           // 目前為止的標頭檢查都通過
    reg [15:0] ulen   = 16'd0;          // UDP 長度（含 8 bytes 標頭）
    reg [15:0] pcnt   = 16'd0;          // 已經過了幾個 payload 位置
    wire [10:0] i      = sof ? 11'd0 : idx;          // 這個 byte 的編號
    wire [31:0] crc_in = sof ? 32'hFFFFFFFF : crc;

    always @(posedge clk) begin
        pay_valid <= 1'b0;
        pay_first <= 1'b0;
        pkt_good  <= 1'b0;
        pkt_bad   <= 1'b0;

        if (valid) begin
            crc <= crc_byte(crc_in, data);
            idx <= i + 1'b1;

            // ---------- 標頭檢查（大端序，逐 byte 比對） ----------
            if (sof)                    hdr_ok <= (data == MY_MAC[47:40]);
            else if (i <= 11'd5)        hdr_ok <= hdr_ok & (data == MY_MAC[8* (5-i) +: 8]);
            else if (i == 11'd12)       hdr_ok <= hdr_ok & (data == 8'h08); // IPv4
            else if (i == 11'd13)       hdr_ok <= hdr_ok & (data == 8'h00);
            else if (i == 11'd14)       hdr_ok <= hdr_ok & (data == 8'h45); // 20 bytes 標頭
            else if (i == 11'd20)       hdr_ok <= hdr_ok & ((data & 8'h3F) == 8'h00);   // 不是分段
            else if (i == 11'd21)       hdr_ok <= hdr_ok & (data == 8'h00);
            else if (i == 11'd23)       hdr_ok <= hdr_ok & (data == 8'd17); // UDP
            else if (i >= 11'd30 && i <= 11'd33)
                                        hdr_ok <= hdr_ok & (data == MY_IP[8* (33-i) +: 8]);
            else if (i == 11'd36)       hdr_ok <= hdr_ok & (data == MY_PORT[15:8]);
            else if (i == 11'd37)       hdr_ok <= hdr_ok & (data == MY_PORT[7:0]);

            if (i == 11'd38) ulen[15:8] <= data;
            if (i == 11'd39) ulen[7:0]  <= data;

            // ---------- payload：第 42 個 byte 起，長度由 UDP 長度決定 -------- --
            if (sof)
                pcnt <= 16'd0;
            else if (i >= 11'd42) begin
                if (hdr_ok && (pcnt + 16'd8 < ulen)) begin
                    pay_data  <= data;
                    pay_valid <= 1'b1;
                    pay_first <= (pcnt == 16'd0);
                end
                pcnt <= pcnt + 1'b1;
            end
        end

        // ---------- 封包結束：這時才知道 CRC ----------
        if (eof) begin
            total_count <= total_count + 1'b1;
            if (hdr_ok && idx >= 11'd42) begin
                if (idx >= 11'd64 && crc == 32'hDEBB20E3) begin
                    good_count <= good_count + 1'b1;
                    pkt_good   <= 1'b1;
                end else begin
                    bad_count  <= bad_count + 1'b1;
                    pkt_bad    <= 1'b1;
                end
            end
        end
    end
endmodule
