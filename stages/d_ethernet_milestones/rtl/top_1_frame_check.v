// 乙太網路接收測試：PHY 啟動、RMII 接收、CRC32 檢查、計數
module top (
    input  wire        CLK100MHZ,

    // LAN8720A PHY（RMII）
    output wire        ETH_REFCLK,      // FPGA 提供給 PHY 的 50 MHz 時脈
    output wire        ETH_RSTN,        // PHY 重置（低電位有效）
    input  wire        ETH_CRSDV,
    input  wire [1:0]  ETH_RXD,
    output wire        ETH_TXEN,
    output wire [1:0]  ETH_TXD,

    output wire [15:0] LED
);
    // ---------- 50 MHz 時脈 ----------
    wire clk50, locked;
    clk_wiz_0 u_clk (.clk_in1(CLK100MHZ), .clk_out1(clk50), .locked(locked));

    // 用 ODDR 把時脈送到腳位：時脈不能直接當一般訊號接到輸出腳
    ODDR #(
        .DDR_CLK_EDGE("OPPOSITE_EDGE"),
        .INIT(1'b0),
        .SRTYPE("SYNC")
    ) u_refclk (
        .Q(ETH_REFCLK), .C(clk50), .CE(1'b1),
        .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0)
    );

    // ---------- PHY 重置：時脈穩定後，再保持約 20 ms ----------
    reg [20:0] rst_cnt = 21'd0;
    reg        rstn    = 1'b0;
    always @(posedge clk50) begin
        if (!locked) begin
            rst_cnt <= 21'd0;
            rstn    <= 1'b0;
        end else if (!rst_cnt[20]) begin
            rst_cnt <= rst_cnt + 1'b1;
        end else begin
            rstn    <= 1'b1;
        end
    end
    assign ETH_RSTN = rstn;

    // 這一步只收不送：傳送腳位固定為 0，避免 PHY 送出雜訊
    assign ETH_TXEN = 1'b0;
    assign ETH_TXD  = 2'b00;

    // ---------- RMII 輸入先打一拍 ----------
    reg       crs_r = 1'b0;
    reg [1:0] rxd_r = 2'd0;
    always @(posedge clk50) begin
        crs_r <= ETH_CRSDV;
        rxd_r <= ETH_RXD;
    end

    // ---------- 接收與檢查 ----------
    wire [7:0]  data;
    wire        valid, sof, eof;
    wire [15:0] total, ok_count, bad, mine, last_len;
    rmii_rx u_rx (.clk(clk50), .crs_dv(crs_r), .rxd(rxd_r),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    eth_frame_check u_chk (.clk(clk50), .data(data), .valid(valid), .sof(sof), .eof(eof),
                           .total(total), .ok_count(ok_count), .bad(bad), .mine(mine),
                           .last_len(last_len));

    // LED15–8：送給自己的正確幀數，LED7–4：壞幀數，LED3–0：收到的總幀數（低 4 位）
    assign LED = {mine[7:0], bad[3:0], total[3:0]};
endmodule
