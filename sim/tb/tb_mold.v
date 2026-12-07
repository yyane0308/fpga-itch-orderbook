`timescale 1ns / 1ps

module tb_mold;
    reg clk = 1'b0;
    always #10 clk = ~clk;                     // 50 MHz

    localparam STIM_FILE   = "C:/fpga/mold_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/mold_expect.mem";

    reg [3:0]  stim [0:2097151];
    reg [31:0] expv [0:2];

    reg        crs_dv = 1'b0;
    reg  [1:0] rxd    = 2'd0;

    // ---------- RMII → UDP ----------
    wire [7:0]  data;
    wire        valid, sof, eof;
    rmii_rx u_rx (.clk(clk), .crs_dv(crs_dv), .rxd(rxd),
                  .data(data), .valid(valid), .sof(sof), .eof(eof));

    wire [7:0]  pay_data;
    wire        pay_valid, pay_first, pkt_good, pkt_bad;
    wire [15:0] good_count, bad_count, total_count;
    udp_rx u_udp (.clk(clk), .data(data), .valid(valid), .sof(sof), .eof(eof),
                  .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                  .pkt_good(pkt_good), .pkt_bad(pkt_bad),
                  .good_count(good_count), .bad_count(bad_count), .total_count(total_count));

    // ---------- MoldUDP64 + ITCH ----------
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref, next_seq;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, len_err, gap_count;
    mold_itch_rx u_mold (.clk(clk), .pay_data(pay_data), .pay_valid(pay_valid), .pay_first(pay_first),
                         .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
                         .m_shares(m_shares), .m_price(m_price),
                         .msg_count(msg_count), .len_err(len_err), .gap_count(gap_count),
                         .next_seq(next_seq));

    // ---------- order book → BBO → 雜湊 ----------
    wire        up_valid, up_side;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;
    book_core u_book (.clk(clk), .in_valid(m_valid), .in_type(m_type), .in_ref(m_ref),
                      .in_side(m_side), .in_shares(m_shares), .in_price(m_price),
                      .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty));

    wire        bbo_valid, has_bid, has_ask;
    wire [9:0]  bid_lvl, ask_lvl;
    wire [31:0] bid_qty, ask_qty;
    bbo_tracker u_bbo (.clk(clk), .up_valid(up_valid), .up_side(up_side), .up_lvl(up_lvl), .up_qty(up_qty),
                       .bbo_valid(bbo_valid),
                       .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                       .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty));

    wire [31:0] hash;
    bbo_hash u_hash (.clk(clk), .bbo_valid(bbo_valid),
                     .has_bid(has_bid), .bid_lvl(bid_lvl), .bid_qty(bid_qty),
                     .has_ask(has_ask), .ask_lvl(ask_lvl), .ask_qty(ask_qty),
                     .crc(hash));

    integer i, n;

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        n = 0;
        while (stim[n] !== 4'bxxxx) n = n + 1;
        $display("stimulus: %0d cycles", n);

        for (i = 0; i < n; i = i + 1) begin
            @(negedge clk);
            crs_dv = stim[i][2];
            rxd    = stim[i][1:0];
        end
        @(negedge clk);
        crs_dv = 1'b0;
        rxd    = 2'd0;
        repeat (50) @(negedge clk);

        $display("ITCH messages: %0d/%0d, length errors %0d, MoldUDP64 gaps %0d/%0d, UDP CRC errors %0d",
                 msg_count, expv[0], len_err, gap_count, expv[1], bad_count);
        $display("BBO hash: %08X (expected %08X), next seq %0d", ~hash, expv[2], next_seq);
        if (msg_count == expv[0] && len_err == 0 && gap_count == expv[1] &&
            bad_count == 0 && ~hash == expv[2])
            $display("PASS: MoldUDP64 / ITCH order book over Ethernet matches Python");
        else
            $display("FAILED");
        $finish;
    end
endmodule
