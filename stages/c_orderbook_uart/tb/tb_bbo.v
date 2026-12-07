`timescale 1ns / 1ps

module tb_bbo;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam STIM_FILE   = "C:/fpga/book_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/book_expect.mem";
    localparam BBO_FILE    = "C:/fpga/book_bbo.mem";

    reg [7:0]  stim [0:262143];
    reg [31:0] expv [0:32767];
    reg [31:0] bbov [0:32767];

    reg  [7:0]  in_data  = 8'd0;
    reg         in_valid = 1'b0;

    // ---------- 解析器 ----------
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, err_count;
    itch_parser u_parser (
        .clk(clk), .in_data(in_data), .in_valid(in_valid),
        .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
        .m_shares(m_shares), .m_price(m_price),
        .msg_count(msg_count), .err_count(err_count)
    );

    // ---------- order book ----------
    wire        up_valid, up_side;
    wire [9:0]  up_lvl;
    wire [31:0] up_qty;

    book_core u_book (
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

    integer n_events, n_bytes;
    integer i, base;
    integer k = 0, errors = 0, changes = 0;
    integer cyc = 0, t_msg = 0, t_up = 0, lat_book = -1, lat_bbo = -1, lat_bad = 0;
    reg [31:0] g_bid, g_ask, prev_bid = 0, prev_ask = 0, prev_bq = 0, prev_aq = 0;

    always @(posedge clk) begin
        if (m_valid)  t_msg = cyc;
        if (up_valid) t_up  = cyc;

        if (bbo_valid) begin
            // 延遲：解析器輸出 → BBO 輸出，必須每次都一樣
            if (lat_bbo < 0) begin
                lat_bbo  = cyc - t_msg;
                lat_book = cyc - t_up;
            end else if (cyc - t_msg != lat_bbo) begin
                lat_bad = lat_bad + 1;
            end

            // 跟 Python 逐筆比對
            g_bid = has_bid ? (32'h10000 | bid_lvl) : 32'd0;
            g_ask = has_ask ? (32'h10000 | ask_lvl) : 32'd0;
            base  = 4 * k;
            if (g_bid !== bbov[base] || bid_qty !== bbov[base+1] ||
                g_ask !== bbov[base+2] || ask_qty !== bbov[base+3]) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("FAIL bbo #%0d: bid %0d@%0d ask %0d@%0d (expected %h %0d %h %0d)",
                             k, bid_qty, bid_lvl, ask_qty, ask_lvl,
                             bbov[base], bbov[base+1], bbov[base+2], bbov[base+3]);
            end

            // 統計 BBO 實際變動了幾次
            if (g_bid != prev_bid || g_ask != prev_ask || bid_qty != prev_bq || ask_qty != prev_aq)
                changes = changes + 1;
            prev_bid = g_bid;  prev_ask = g_ask;
            prev_bq  = bid_qty; prev_aq = ask_qty;

            k = k + 1;
        end
        cyc = cyc + 1;
    end

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        $readmemh(BBO_FILE,    bbov);
        n_events = expv[0];
        n_bytes  = expv[1];
        $display("stimulus: %0d bytes, expecting %0d BBO outputs", n_bytes, n_events);

        #100;
        for (i = 0; i < n_bytes; i = i + 1) begin      // 每個時脈一個 byte
            @(negedge clk);
            in_data  = stim[i];
            in_valid = 1'b1;
        end
        @(negedge clk);
        in_valid = 1'b0;
        repeat (20) @(negedge clk);

        $display("BBO outputs: got %0d / expected %0d, mismatches %0d", k, n_events, errors);
        $display("BBO actually changed %0d times", changes);
        $display("final BBO: bid %0d @ level %0d, ask %0d @ level %0d", bid_qty, bid_lvl, ask_qty, ask_lvl);
        $display("latency: book update -> BBO = %0d cycles, parsed message -> BBO = %0d cycles (varied %0d times)",
                 lat_book, lat_bbo, lat_bad);
        if (errors == 0 && k == n_events && lat_bad == 0)
            $display("PASS: BBO matches Python reference with fixed latency");
        else
            $display("FAILED");
        $finish;
    end
endmodule
