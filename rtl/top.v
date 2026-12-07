// 乙太網路行情系統：MoldUDP64/ITCH 進 → order book → BBO 變動以 UDP 送出
// SW1 = 0：cut-through（邊收邊處理）；SW1 = 1：store-and-forward（整包收完、CRC 正確才處理）
// 延遲量測：ITCH 訊息最後一個 byte 從網路到達 → TXEN 拉高，記錄最小值與最大值
// SW0 = 0：七段顯示 BBO 雜湊；SW0 = 1：左 4 位 = 最小延遲、右 4 位 = 最大延遲（時脈數，十六進位）
// 時序優化：變動偵測直接比較價位編號，價格換算移到送出前，不在關鍵路徑上
module top (
    input  wire        CLK100MHZ,
    input  wire        SW0,
    input  wire        SW1,

    output wire        ETH_REFCLK,
    output wire        ETH_RSTN,
    input  wire        ETH_CRSDV,
    input  wire [1:0]  ETH_RXD,
    output wire        ETH_TXEN,
    output wire [1:0]  ETH_TXD,

    output reg  [6:0]  SEG,
    output wire        DP,
    output reg  [7:0]  AN,
    output wire [15:0] LED
);
    localparam [31:0] BASE   = 32'd950000;
    localparam [47:0] PC_MAC = 48'h00_11_22_33_44_55;      // 佔位值：上板前改成你電腦網卡的 MAC
    localparam [31:0] PC_IP  = {8'd192, 8'd168, 8'd1, 8'd111};   // 上板前改成你電腦的 IP

    // ---------- 50 MHz 時脈與 PHY ----------
    wire clk50, locked;
    clk_wiz_0 u_clk (.clk_in1(CLK100MHZ), .clk_out1(clk50), .locked(locked));

    ODDR #(.DDR_CLK_EDGE("OPPOSITE_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) u_refclk (
        .Q(ETH_REFCLK), .C(clk50), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0)
    );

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

    reg       crs_r = 1'b0;
    reg [1:0] rxd_r = 2'd0;
    always @(posedge clk50) begin
        crs_r <= ETH_CRSDV;
        rxd_r <= ETH_RXD;
    end

    // ---------- 開關同步 ----------
    reg [1:0] sw0_sync = 2'b00, sw1_sync = 2'b00;
    always @(posedge clk50) begin
        sw0_sync <= {sw0_sync[0], SW0};
        sw1_sync <= {sw1_sync[0], SW1};
    end
    wire saf_mode = sw1_sync[1];
    // ---------- 自由計數的 cycle 計數器 ----------
    reg [31:0] cyc = 32'd0;
    always @(posedge clk50) cyc <= cyc + 1'b1;

    // ==================== 接收：RMII → UDP ====================
    wire [7:0] data;
    wire       valid, sof, eof;
    rmii_rx u_rx (.clk(clk50), .crs_dv(crs_r), .rxd(rxd_r),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    wire [7:0]  pay_data;
    wire        pay_valid, pay_first, pkt_good, pkt_bad;
    wire [15:0] good_count, bad_count, total_count;
    udp_rx u_udp (.clk(clk50), .data(data), .valid(valid), .sof(sof), .eof(eof),
                  .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                  .pkt_good(pkt_good), .pkt_bad(pkt_bad),
                  .good_count(good_count), .bad_count(bad_count), .total_count(total_count));

    // ==================== store-and-forward 暫存區 ====================
    wire [7:0]  saf_data;
    wire        saf_valid, saf_first;
    wire [31:0] saf_ts;
    saf_buffer u_saf (
        .clk(clk50),
        .in_data(pay_data), .in_valid(pay_valid), .in_first(pay_first), .in_ts(cyc),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad),
        .out_data(saf_data), .out_valid(saf_valid), .out_first(saf_first), .out_ts(saf_ts)
    );

    wire [7:0]  feed_data  = saf_mode ? saf_data  : pay_data;
    wire        feed_valid = saf_mode ? saf_valid : pay_valid;
    wire        feed_first = saf_mode ? saf_first : pay_first;
    wire [31:0] feed_ts    = saf_mode ? saf_ts    : cyc;

    // ==================== MoldUDP64 + ITCH ====================
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref, next_seq;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, len_err, gap_count;
    mold_itch_rx u_mold (.clk(clk50), .pay_data(feed_data), .pay_valid(feed_valid), .pay_first(feed_first),
                         .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
                         .m_shares(m_shares), .m_price(m_price),
                         .msg_count(msg_count), .len_err(len_err), .gap_count(gap_count),
                         .next_seq(next_seq));

    reg [31:0] ts_p1 = 32'd0, ts_p2 = 32'd0, t_msg = 32'd0;
    always @(posedge clk50) begin
        ts_p1 <= feed_ts;
        ts_p2 <= ts_p1;
        if (m_valid) t_msg <= ts_p2;
    end

    // ==================== order book → BBO ====================
    wire        up_valid, up_side, up_clear;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;
    book_core #(.BASE(BASE)) u_book (
        .clk(clk50), .in_valid(m_valid), .in_type(m_type), .in_ref(m_ref),
        .in_side(m_side), .in_shares(m_shares), .in_price(m_price),
        .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty),
        .up_clear(up_clear)
    );

    wire        bbo_valid, has_bid, has_ask;
    wire [9:0]  bid_lvl, ask_lvl;
    wire [31:0] bid_qty, ask_qty;
    bbo_tracker u_bbo (.clk(clk50), .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl),
                       .up_qty(up_qty), .up_clear(up_clear),
                       .bbo_valid(bbo_valid),
                       .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                       .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty));

    wire [31:0] hash;
    bbo_hash u_hash (.clk(clk50), .clear(up_clear), .bbo_valid(bbo_valid),
                     .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                     .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty),
                     .crc(hash));

    // ==================== BBO 變動偵測 + 合併 + 延遲量測 ====================
    // 直接比較 {有無、價位編號、數量}：價位相同價格就相同，不需要先乘 100 再加 BASE
    wire [85:0] bbo_now  = {has_bid, bid_lvl, bid_qty, has_ask, ask_lvl, ask_qty};
    reg  [85:0] last_bbo = 86'd0;
    wire        changed  = (bbo_now != last_bbo);

    reg  [31:0] seq       = 32'd0;
    reg         pend      = 1'b0;
    reg  [31:0] pend_seq  = 32'd0;
    reg  [85:0] pend_bbo  = 86'd0;
    reg  [31:0] pend_t    = 32'd0;
    reg  [15:0] conflated = 16'd0;
    reg  [15:0] tx_count  = 16'd0;
    reg  [15:0] lat_min   = 16'hFFFF;
    reg  [15:0] lat_max   = 16'd0;
    wire        tx_ready;

    wire [31:0] lat_now = cyc + 32'd1 - pend_t;

    always @(posedge clk50) begin
        if (pend && tx_ready) begin
            pend     <= 1'b0;
            tx_count <= tx_count + 1'b1;
            if (lat_now[15:0] < lat_min) lat_min <= lat_now[15:0];
            if (lat_now[15:0] > lat_max) lat_max <= lat_now[15:0];
        end

        if (up_clear) begin
            seq      <= 32'd0;
            last_bbo <= 86'd0;
            lat_min  <= 16'hFFFF;
            lat_max  <= 16'd0;
        end else if (bbo_valid) begin
            seq <= seq + 1'b1;
            if (changed) begin
                last_bbo <= bbo_now;
                if (pend && !tx_ready) conflated <= conflated + 1'b1;
                pend     <= 1'b1;
                pend_seq <= seq + 32'd1;
                pend_bbo <= bbo_now;
                pend_t   <= t_msg;
            end
        end
    end

    // ---------- 回報內容：送出前才把價位換算成價格（另一條不急的路徑） ----------
    wire        p_hb = pend_bbo[85];
    wire [9:0]  p_bl = pend_bbo[84:75];
    wire [31:0] p_bq = pend_bbo[74:43];
    wire        p_ha = pend_bbo[42];
    wire [9:0]  p_al = pend_bbo[41:32];
    wire [31:0] p_aq = pend_bbo[31:0];

    wire [31:0] p_bp = p_hb ? BASE + {22'd0, p_bl} * 32'd100 : 32'd0;
    wire [31:0] p_ap = p_ha ? BASE + {22'd0, p_al} * 32'd100 : 32'd0;

    wire [159:0] rep = {pend_seq, p_bp, p_bq, p_ap, p_aq};

    reg [7:0] chk;
    integer   ci;
    always @(*) begin
        chk = 8'd0;
        for (ci = 0; ci < 20; ci = ci + 1)
            chk = chk ^ rep[8*ci +: 8];
    end

    // ==================== 傳送 ====================
    wire       txen;
    wire [1:0] txd;
    udp_tx #(.DST_MAC(PC_MAC), .DST_IP(PC_IP)) u_tx (
        .clk(clk50), .s_valid(pend), .s_ready(tx_ready),
        .payload({8'h5B, rep, chk}),
        .txen(txen), .txd(txd)
    );

    reg       txen_n = 1'b0;
    reg [1:0] txd_n  = 2'b00;
    always @(negedge clk50) begin
        txen_n <= txen;
        txd_n  <= txd;
    end
    assign ETH_TXEN = txen_n;
    assign ETH_TXD  = txd_n;

    // ==================== 除錯計數器 ====================
    reg [3:0] s_seen   = 4'd0;
    reg [3:0] clr_seen = 4'd0;
    always @(posedge clk50) begin
        if (m_valid && m_type == "S") s_seen   <= s_seen + 1'b1;
        if (up_clear)                 clr_seen <= clr_seen + 1'b1;
    end
    // ==================== ILA ====================
    ila_0 u_ila (
        .clk    (clk50),
        .probe0 (feed_valid),
        .probe1 (m_valid),
        .probe2 (m_type),
        .probe3 (up_valid),
        .probe4 (bbo_valid),
        .probe5 (changed),
        .probe6 (pend),
        .probe7 (tx_ready),
        .probe8 (txen),
        .probe9 (lat_now[15:0])
    );

    // ==================== 七段顯示器 ====================
    wire [31:0] shown = sw0_sync[1] ? {lat_min, lat_max} : ~hash;

    reg  [18:0] refresh = 19'd0;
    always @(posedge clk50) refresh <= refresh + 1'b1;
    wire [2:0] idx = refresh[18:16];

    reg [3:0] nib;
    always @(*) begin
        AN      = 8'hFF;
        AN[idx] = 1'b0;
        nib     = shown[4*idx +: 4];
    end

    always @(*) begin
        case (nib)
            4'h0: SEG = 7'b1000000;
            4'h1: SEG = 7'b1111001;
            4'h2: SEG = 7'b0100100;
            4'h3: SEG = 7'b0110000;
            4'h4: SEG = 7'b0011001;
            4'h5: SEG = 7'b0010010;
            4'h6: SEG = 7'b0000010;
            4'h7: SEG = 7'b1111000;
            4'h8: SEG = 7'b0000000;
            4'h9: SEG = 7'b0010000;
            4'hA: SEG = 7'b0001000;
            4'hB: SEG = 7'b0000011;
            4'hC: SEG = 7'b1000110;
            4'hD: SEG = 7'b0100001;
            4'hE: SEG = 7'b0000110;
            default: SEG = 7'b0001110;
        endcase
    end
    assign DP = 1'b1;

    assign LED = {tx_count[7:0], clr_seen, s_seen};
endmodule
