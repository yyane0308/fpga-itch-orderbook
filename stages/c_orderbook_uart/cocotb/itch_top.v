// cocotb 用的頂層包裝：ITCH 解析 → order book → BBO
module itch_top (
    input  wire        clk,
    input  wire [7:0]  in_data,
    input  wire        in_valid,

    output wire        bbo_valid,
    output wire        has_bid,
    output wire [9:0]  bid_lvl,
    output wire [31:0] bid_qty,
    output wire        has_ask,
    output wire [9:0]  ask_lvl,
    output wire [31:0] ask_qty,

    output wire [15:0] msg_count,
    output wire [15:0] err_count
);
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref;
    wire [31:0] m_shares, m_price;

    itch_parser u_parser (
        .clk(clk), .in_data(in_data), .in_valid(in_valid),
        .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
        .m_shares(m_shares), .m_price(m_price),
        .msg_count(msg_count), .err_count(err_count)
    );

    wire        up_valid, up_side;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;

    book_core u_book (
        .clk(clk), .in_valid(m_valid), .in_type(m_type), .in_ref(m_ref),
        .in_side(m_side), .in_shares(m_shares), .in_price(m_price),
        .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty)
    );

    bbo_tracker u_bbo (
        .clk(clk), .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty),
        .bbo_valid(bbo_valid),
        .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
        .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty)
    );
endmodule
