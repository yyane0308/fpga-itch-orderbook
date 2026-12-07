// 乙太網路 ITCH order book：MoldUDP64 over UDP → order book → BBO 雜湊顯示在七段顯示器
module top (
    input  wire        CLK100MHZ,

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
    assign ETH_TXEN = 1'b0;
    assign ETH_TXD  = 2'b00;

    reg       crs_r = 1'b0;
    reg [1:0] rxd_r = 2'd0;
    always @(posedge clk50) begin
        crs_r <= ETH_CRSDV;
        rxd_r <= ETH_RXD;
    end

    // ---------- RMII → UDP ----------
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

    // ---------- MoldUDP64 + ITCH ----------
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref, next_seq;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, len_err, gap_count;
    mold_itch_rx u_mold (.clk(clk50), .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                         .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
                         .m_shares(m_shares), .m_price(m_price),
                         .msg_count(msg_count), .len_err(len_err), .gap_count(gap_count),
                         .next_seq(next_seq));

    // ---------- order book → BBO → 雜湊 ----------
    wire        up_valid, up_side;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;
    book_core u_book (.clk(clk50), .in_valid(m_valid), .in_type(m_type), .in_ref(m_ref),
                      .in_side(m_side), .in_shares(m_shares), .in_price(m_price),
                      .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty));

    wire        bbo_valid, has_bid, has_ask;
    wire [9:0]  bid_lvl, ask_lvl;
    wire [31:0] bid_qty, ask_qty;
    bbo_tracker u_bbo (.clk(clk50), .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty),
                       .bbo_valid(bbo_valid),
                       .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                       .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty));

    wire [31:0] hash;
    bbo_hash u_hash (.clk(clk50), .bbo_valid(bbo_valid),
                     .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                     .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty),
                     .crc(hash));

    // ---------- 七段顯示器：8 位十六進位顯示 BBO 雜湊 ----------
    wire [31:0] shown = ~hash;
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

    // LED15–8：ITCH 訊息數（低 8 位），LED7–4：MoldUDP64 缺號，LED3–0：UDP CRC 錯誤
    assign LED = {msg_count[7:0], gap_count[3:0], bad_count[3:0]};
endmodule
