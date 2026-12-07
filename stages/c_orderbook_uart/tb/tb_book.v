`timescale 1ns / 1ps

module tb_book;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam STIM_FILE   = "C:/fpga/book_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/book_expect.mem";
    localparam BID_FILE    = "C:/fpga/book_final_bid.mem";
    localparam ASK_FILE    = "C:/fpga/book_final_ask.mem";

    reg [7:0]  stim      [0:262143];
    reg [31:0] expv      [0:32767];
    reg [31:0] final_bid [0:1023];
    reg [31:0] final_ask [0:1023];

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

    integer n_events, n_bytes;
    integer i, base;
    integer k = 0, errors = 0, book_errors = 0;
    integer cyc = 0, start_cyc = 0, latency = -1;

    // 每則訊息的更新，跟 Python 逐筆比對
    always @(posedge clk) begin
        if (m_valid) start_cyc = cyc;
        if (up_valid) begin
            if (latency < 0) latency = cyc - start_cyc;
            base = 2 + 3 * k;
            if (up_side !== expv[base][0] || up_lvl !== expv[base+1][9:0] || up_qty !== expv[base+2]) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("FAIL event #%0d: side=%0d lvl=%0d qty=%0d (expected %0d %0d %0d)",
                             k, up_side, up_lvl, up_qty, expv[base], expv[base+1], expv[base+2]);
            end
            k = k + 1;
        end
        cyc = cyc + 1;
    end

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        $readmemh(BID_FILE,    final_bid);
        $readmemh(ASK_FILE,    final_ask);
        n_events = expv[0];
        n_bytes  = expv[1];
        $display("stimulus: %0d bytes, expecting %0d book updates", n_bytes, n_events);

        #100;
        for (i = 0; i < n_bytes; i = i + 1) begin      // 每個時脈一個 byte
            @(negedge clk);
            in_data  = stim[i];
            in_valid = 1'b1;
        end
        @(negedge clk);
        in_valid = 1'b0;
        repeat (20) @(negedge clk);

        // 最後：直接讀出 FPGA 裡整張價位表，跟 Python 的最終 book 逐格比對
        for (i = 0; i < 1024; i = i + 1) begin
            if (u_book.bid_mem[i] !== final_bid[i]) begin
                book_errors = book_errors + 1;
                if (book_errors <= 5) $display("FAIL bid level %0d: %0d vs %0d", i, u_book.bid_mem[i], final_bid[i]);
            end
            if (u_book.ask_mem[i] !== final_ask[i]) begin
                book_errors = book_errors + 1;
                if (book_errors <= 5) $display("FAIL ask level %0d: %0d vs %0d", i, u_book.ask_mem[i], final_ask[i]);
            end
        end
        $display("updates: got %0d / expected %0d, mismatches %0d", k, n_events, errors);
        $display("final book: %0d of 2048 levels differ", book_errors);
        $display("book update latency: %0d clock cycles", latency);
        if (errors == 0 && k == n_events && book_errors == 0 && err_count == 0)
            $display("PASS: order book matches Python reference");
        else
            $display("FAILED");
        $finish;
    end
endmodule
