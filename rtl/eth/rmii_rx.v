// RMII 接收（100 Mbps）：dibit → byte，偵測前導碼 / SFD / 幀結束
module rmii_rx (
    input  wire       clk,              // 50 MHz
    input  wire       crs_dv,
    input  wire [1:0] rxd,

    output reg  [7:0] data  = 8'd0,
    output reg        valid = 1'b0,     // 收到一個完整 byte
    output reg        sof   = 1'b0,     // 這個 byte 是幀的第一個 byte
    output reg        eof   = 1'b0      // 幀結束
);
    localparam [1:0] IDLE = 2'd0, PRE = 2'd1, DATA = 2'd2;

    reg [1:0] state = IDLE;
    reg [1:0] dcnt  = 2'd0;             // 目前是這個 byte 的第幾個 dibit
    reg [7:0] sh    = 8'd0;
    reg       crs_d = 1'b0;
    reg       first = 1'b0;

    always @(posedge clk) begin
        valid <= 1'b0;
        sof   <= 1'b0;
        eof   <= 1'b0;
        crs_d <= crs_dv;

        case (state)
            IDLE: begin                               // 等前導碼的第一個 01
                if (crs_dv && rxd == 2'b01) state <= PRE;
            end

            PRE: begin                                // 前導碼 01 01 01 ...，遇到 11 就是 SFD 結尾
                if (!crs_dv)              state <= IDLE;
                else if (rxd == 2'b11) begin
                    state <= DATA;
                    dcnt  <= 2'd0;
                    first <= 1'b1;
                end else if (rxd != 2'b01) state <= IDLE;
            end

            DATA: begin
                if (!crs_dv && !crs_d) begin          // 連續兩個時脈 CRS_DV = 0 才是真的結束
                    state <= IDLE;
                    eof   <= 1'b1;
                end else begin
                    sh   <= {rxd, sh[7:2]};           // LSB 先到，從左邊推入
                    dcnt <= dcnt + 1'b1;
                    if (dcnt == 2'd3) begin
                        data  <= {rxd, sh[7:2]};
                        valid <= 1'b1;
                        sof   <= first;
                        first <= 1'b0;
                    end
                end
            end

            default: state <= IDLE;
        endcase
    end
endmodule
