// ==================== UART 接收（同之前） ====================
module uart_rx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data  = 8'd0,
    output reg        valid = 1'b0
);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

    reg [1:0] sync = 2'b11;
    always @(posedge clk) sync <= {sync[0], rx};
    wire rx_s = sync[1];

    reg [1:0] state   = IDLE;
    reg [$clog2(CLKS_PER_BIT)-1:0] cnt = 0;
    reg [2:0] bit_idx = 3'd0;
    reg [7:0] shift   = 8'd0;

    always @(posedge clk) begin
        valid <= 1'b0;
        case (state)
            IDLE: begin
                cnt     <= 0;
                bit_idx <= 0;
                if (rx_s == 1'b0) state <= START;
            end
            START: begin
                if (cnt == CLKS_PER_BIT/2 - 1) begin
                    cnt   <= 0;
                    state <= (rx_s == 1'b0) ? DATA : IDLE;
                end else cnt <= cnt + 1'b1;
            end
            DATA: begin
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    shift <= {rx_s, shift[7:1]};
                    if (bit_idx == 3'd7) state <= STOP;
                    else                 bit_idx <= bit_idx + 1'b1;
                end else cnt <= cnt + 1'b1;
            end
            STOP: begin
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    state <= IDLE;
                    if (rx_s == 1'b1) begin
                        data  <= shift;
                        valid <= 1'b1;
                    end
                end else cnt <= cnt + 1'b1;
            end
        endcase
    end
endmodule

// ==================== 頂層 ====================
module top (
    input  wire        CLK100MHZ,
    input  wire        UART_TXD_IN,       // 電腦 → FPGA
    output reg  [6:0]  SEG,               // {g,f,e,d,c,b,a}，低電位亮
    output wire        DP,
    output reg  [7:0]  AN,
    output wire [15:0] LED,
    output wire        LED16_R, LED16_G, LED16_B
);
    wire clk = CLK100MHZ;

    // ---------- UART → 解析器 ----------
    wire [7:0] rx_data;
    wire       rx_valid;
    uart_rx u_rx (.clk(clk), .rx(UART_TXD_IN), .data(rx_data), .valid(rx_valid));

    wire        m_valid;
    wire [31:0] m_seq, m_size, m_secid, m_rptseq;
    wire [63:0] m_px9;
    wire [7:0]  m_side;
    wire [15:0] msg_count, err_count, gap_count, drop_count;

    mdp_parser u_parser (
        .clk(clk), .in_data(rx_data), .in_valid(rx_valid),
        .m_valid(m_valid), .m_ready(1'b1),     // 顯示端隨時可以收
        .m_seq(m_seq), .m_px9(m_px9), .m_size(m_size),
        .m_secid(m_secid), .m_rptseq(m_rptseq), .m_side(m_side),
        .msg_count(msg_count), .err_count(err_count),
        .gap_count(gap_count), .drop_count(drop_count)
    );

    // ---------- 價格轉十進位 ----------
    wire        bcd_busy, bcd_done;
    wire [79:0] px_bcd;
    bin2bcd #(.W(64), .D(20)) u_bcd (
        .clk(clk), .start(m_valid), .bin(m_px9),
        .busy(bcd_busy), .done(bcd_done), .bcd(px_bcd)
    );

    // PRICE9：丟掉最後 9 位數，取第 9〜16 位數當整數價格
    reg [31:0] disp = 32'd0;
    reg [7:0]  side = 8'd0;
    always @(posedge clk) begin
        if (m_valid)  side <= m_side;
        if (bcd_done) disp <= px_bcd[4*9 +: 32];
    end

    // ---------- 七段顯示器掃描 ----------
    reg [19:0] refresh = 20'd0;
    always @(posedge clk) refresh <= refresh + 1'b1;
    wire [2:0] idx = refresh[19:17];

    // 前導零不顯示：blank[k] = 第 k 位以上全是 0（個位數永遠顯示）
    reg [8:0] blank;
    integer b;
    always @(*) begin
        blank[8] = 1'b1;
        for (b = 7; b >= 0; b = b - 1)
            blank[b] = blank[b+1] && (disp[4*b +: 4] == 4'd0) && (b != 0);
    end

    reg [3:0] digit;
    always @(*) begin
        AN      = 8'hFF;
        AN[idx] = 1'b0;
        digit   = blank[idx] ? 4'hF : disp[4*idx +: 4];
    end

    always @(*) begin
        case (digit)
            4'd0:    SEG = 7'b1000000;
            4'd1:    SEG = 7'b1111001;
            4'd2:    SEG = 7'b0100100;
            4'd3:    SEG = 7'b0110000;
            4'd4:    SEG = 7'b0011001;
            4'd5:    SEG = 7'b0010010;
            4'd6:    SEG = 7'b0000010;
            4'd7:    SEG = 7'b1111000;
            4'd8:    SEG = 7'b0000000;
            4'd9:    SEG = 7'b0010000;
            default: SEG = 7'b1111111;
        endcase
    end
    assign DP = 1'b1;

    // ---------- 狀態燈 ----------
    // 台灣慣例：外盤（買方主動）紅、內盤（賣方主動）綠；只亮最低亮度的一個顏色避免刺眼
    assign LED16_R = (side == 8'd1) & refresh[0] & refresh[1] & refresh[2];
    assign LED16_G = (side == 8'd2) & refresh[0] & refresh[1] & refresh[2];
    assign LED16_B = 1'b0;

    // LED15–8：有效訊息數，LED7–4：錯誤數，LED3–0：缺號次數（各取低位）
    assign LED = {msg_count[7:0], err_count[3:0], gap_count[3:0]};
endmodule
