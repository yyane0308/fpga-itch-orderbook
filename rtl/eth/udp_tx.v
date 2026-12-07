// UDP 傳送：組出完整的乙太網路 / IPv4 / UDP 封包，經 RMII 送出（每個時脈 2 位元）
// payload 固定 22 bytes，高位元組先送；整個標頭是常數，IP checksum 在合成時算好
module udp_tx #(
    parameter [47:0] SRC_MAC  = 48'h02_00_00_00_00_02,
    parameter [47:0] DST_MAC  = 48'h00_11_22_33_44_55,
    parameter [31:0] SRC_IP   = {8'd192, 8'd168, 8'd1, 8'd250},
    parameter [31:0] DST_IP   = {8'd192, 8'd168, 8'd1, 8'd100},
    parameter [15:0] SRC_PORT = 16'd5000,
    parameter [15:0] DST_PORT = 16'd6000
)(
    input  wire         clk,                 // 50 MHz
    input  wire         s_valid,
    output wire         s_ready,
    input  wire [175:0] payload,             // 22 bytes

    output reg          txen = 1'b0,         // 上升沿產生，頂層再用下降沿送到腳位
    output reg  [1:0]   txd  = 2'b00
);
    // ---------- IPv4 標頭檢查碼：合成時就算好（constant function） ----------
    localparam [15:0] IP_LEN  = 16'd50;      // 20 (IP) + 8 (UDP) + 22 (payload)
    localparam [15:0] UDP_LEN = 16'd30;      // 8 + 22

    function [15:0] ip_csum(input [31:0] sip, input [31:0] dip);
        reg [31:0] s;
        begin
            s = 32'h4500 + IP_LEN + 32'h0000 + 32'h4000 + 32'h4011
              + sip[31:16] + sip[15:0] + dip[31:16] + dip[15:0];
            s = (s & 32'hFFFF) + (s >> 16);
            s = (s & 32'hFFFF) + (s >> 16);
            ip_csum = ~s[15:0];
        end
    endfunction

    localparam [15:0] CSUM = ip_csum(SRC_IP, DST_IP);

    // 42 bytes 標頭：乙太網路 14 + IPv4 20 + UDP 8
    localparam [335:0] HDR = {
        DST_MAC, SRC_MAC, 16'h0800,                         // 乙太網路
        8'h45, 8'h00, IP_LEN, 16'h0000, 16'h4000,           // IPv4：版本/長度、總長、ID、不分段
        8'd64, 8'd17, CSUM, SRC_IP, DST_IP,                 //       TTL、 UDP、checksum、位址
        SRC_PORT, DST_PORT, UDP_LEN, 16'h0000               // UDP：checksum 填 0 = 不檢查
    };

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

    // ---------- 傳送狀態機 ----------
    localparam [2:0] IDLE = 3'd0, PRE = 3'd1, BODY = 3'd2, FCS = 3'd3, GAP = 3'd4;

    reg [2:0]   state = IDLE;
    reg [6:0]   cnt   = 7'd0;                // 這一段的第幾個 byte
    reg [1:0]   dib   = 2'd0;                // 這個 byte 的第幾個 dibit
    reg [7:0]   sh    = 8'd0;                // 正在送的 byte
    reg [511:0] body  = 512'd0;              // 64 bytes：標頭 + payload
    reg [31:0]  crc   = 32'hFFFFFFFF;
    reg [31:0]  fcs   = 32'd0;
    assign s_ready = (state == IDLE);

    always @(posedge clk) begin
        case (state)
            IDLE: begin
                txen <= 1'b0;
                txd  <= 2'b00;
                if (s_valid) begin
                    body  <= {HDR, payload};
                    sh    <= 8'h55;
                    cnt   <= 7'd0;
                    dib   <= 2'd0;
                    crc   <= 32'hFFFFFFFF;
                    state <= PRE;
                end
            end

            PRE, BODY, FCS: begin
                txen <= 1'b1;
                txd  <= sh[1:0];             // LSB 先送
                sh   <= sh >> 2;
                dib  <= dib + 1'b1;

                if (dib == 2'd3) begin       // 這個 byte 送完，準備下一個
                    cnt <= cnt + 1'b1;
                    case (state)
                        PRE: begin           // 7 × 0x55 + 0xD5
                            if (cnt == 7'd6) begin
                                sh <= 8'hD5;
                            end else if (cnt == 7'd7) begin
                                state <= BODY;
                                cnt   <= 7'd0;
                                sh    <= body[511:504];
                                crc   <= crc_byte(crc, body[511:504]);
                                body  <= body << 8;
                            end else begin
                                sh <= 8'h55;
                            end
                        end

                        BODY: begin          // 64 bytes，邊送邊算 CRC
                            if (cnt == 7'd63) begin
                                state <= FCS;
                                cnt   <= 7'd0;
                                sh    <= ~crc[7:0];
                                fcs   <= ~crc;
                            end else begin
                                sh   <= body[511:504];
                                crc  <= crc_byte(crc, body[511:504]);
                                body <= body << 8;
                            end
                        end

                        FCS: begin           // 4 bytes，LSB 先
                            if (cnt == 7'd3) begin
                                state <= GAP;
                                cnt   <= 7'd0;
                            end else begin
                                sh <= fcs[8*(cnt+1) +: 8];
                            end
                        end

                        default: ;
                    endcase
                end
            end

            GAP: begin                       // 幀間距 12 bytes = 48 個時脈
                txen <= 1'b0;
                txd  <= 2'b00;
                cnt  <= cnt + 1'b1;
                if (cnt == 7'd47) state <= IDLE;
            end

            default: state <= IDLE;
        endcase
    end
endmodule
