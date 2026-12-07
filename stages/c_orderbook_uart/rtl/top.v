// ==================== UART 接收 ====================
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

// ==================== UART 傳送 ====================
module uart_tx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       start,
    output reg        tx = 1'b1,
    output wire       busy
);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

    reg [1:0] state   = IDLE;
    reg [$clog2(CLKS_PER_BIT)-1:0] cnt = 0;
    reg [2:0] bit_idx = 3'd0;
    reg [7:0] shift   = 8'd0;

    assign busy = (state != IDLE);

    always @(posedge clk) begin
        case (state)
            IDLE: begin
                tx      <= 1'b1;
                cnt     <= 0;
                bit_idx <= 0;
                if (start) begin
                    shift <= data;
                    state <= START;
                end
            end
            START: begin
                tx <= 1'b0;
                if (cnt == CLKS_PER_BIT - 1) begin cnt <= 0; state <= DATA; end
                else cnt <= cnt + 1'b1;
            end
            DATA: begin
                tx <= shift[0];
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    shift <= {1'b0, shift[7:1]};
                    if (bit_idx == 3'd7) state <= STOP;
                    else                 bit_idx <= bit_idx + 1'b1;
                end else cnt <= cnt + 1'b1;
            end
            STOP: begin
                tx <= 1'b1;
                if (cnt == CLKS_PER_BIT - 1) begin cnt <= 0; state <= IDLE; end
                else cnt <= cnt + 1'b1;
            end
        endcase
    end
endmodule
// ==================== 頂層 ====================
module top (
    input  wire        CLK100MHZ,
    input  wire        UART_TXD_IN,       // 電腦 → FPGA：ITCH 行情
    output wire        UART_RXD_OUT,      // FPGA → 電腦：BBO 變動
    output wire [15:0] LED
);
    wire clk = CLK100MHZ;
    localparam [31:0] BASE = 32'd950000;   // 價位 0 = $95.0000

    // ---------- UART → ITCH 解析 ----------
    wire [7:0] rx_data;
    wire       rx_valid;
    uart_rx u_rx (.clk(clk), .rx(UART_TXD_IN), .data(rx_data), .valid(rx_valid));

    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, err_count;

    itch_parser u_parser (
        .clk(clk), .in_data(rx_data), .in_valid(rx_valid),
        .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
        .m_shares(m_shares), .m_price(m_price),
        .msg_count(msg_count), .err_count(err_count)
    );

    // ---------- order book ----------
    wire        up_valid, up_side;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;

    book_core #(.BASE(BASE)) u_book (
        .clk(clk), .in_valid(m_valid), .in_type(m_type), .in_ref(m_ref),
        .in_side(m_side), .in_shares(m_shares), .in_price(m_price),
        .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty)
    );

    // ---------- BBO ----------
    wire        bbo_valid, has_bid, has_ask;
    wire [9:0]  bid_lvl, ask_lvl;
    wire [31:0] bid_qty, ask_qty;
    bbo_tracker u_bbo (
        .clk(clk), .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty),
        .bbo_valid(bbo_valid),
        .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
        .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty)
    );

    // 價位 → 價格
    wire [31:0] bid_px = has_bid ? BASE + {22'd0, bid_lvl} * 32'd100 : 32'd0;
    wire [31:0] ask_px = has_ask ? BASE + {22'd0, ask_lvl} * 32'd100 : 32'd0;

    // ---------- BBO 變動偵測 + 合併 ----------
    reg  [31:0]  seq     = 32'd0;          // 已處理幾則訊息
    reg  [31:0]  last_bp = 32'd0, last_bq = 32'd0, last_ap = 32'd0, last_aq = 32'd0;
    reg          pend      = 1'b0;          // 有一筆 BBO 等著送
    reg  [159:0] pend_data = 160'd0;
    reg  [15:0]  conflated = 16'd0;         // 被合併掉（覆蓋）的次數
    wire         rep_ready;

    wire changed = (bid_px != last_bp) || (bid_qty != last_bq) ||
                   (ask_px != last_ap) || (ask_qty != last_aq);

    always @(posedge clk) begin
        if (pend && rep_ready) pend <= 1'b0;          // 編碼器收走了

        if (bbo_valid) begin
            seq <= seq + 1'b1;
            if (changed) begin
                last_bp <= bid_px;  last_bq <= bid_qty;
                last_ap <= ask_px;  last_aq <= ask_qty;
                if (pend && !rep_ready) conflated <= conflated + 1'b1;   // 舊的還沒送，被覆蓋
                pend      <= 1'b1;
                pend_data <= {seq + 32'd1, bid_px, bid_qty, ask_px, ask_qty};
            end
        end
    end

    // ---------- 回報 → UART ----------
    wire [7:0] tx_data;
    wire       tx_start, tx_busy;

    bbo_tx u_rep (
        .clk(clk), .s_valid(pend), .s_ready(rep_ready), .payload(pend_data),
        .tx_data(tx_data), .tx_start(tx_start), .tx_busy(tx_busy)
    );

    uart_tx u_tx (.clk(clk), .data(tx_data), .start(tx_start),
                  .tx(UART_RXD_OUT), .busy(tx_busy));

    // ---------- 狀態燈 ----------
    // LED15：有錯誤封包，LED14：發生過合併，LED9–0：最佳買價的價位編號（看得到行情在動）
    assign LED = {err_count != 16'd0, conflated != 16'd0, 4'd0, bid_lvl};
endmodule
