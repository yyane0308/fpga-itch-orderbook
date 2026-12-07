`timescale 1ns / 1ps

module tb_parser;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam STIM_FILE   = "C:/fpga/stim.mem";
    localparam EXPECT_FILE = "C:/fpga/expect.mem";

    reg [7:0]  stim [0:4095];
    reg [31:0] expv [0:4095];

    reg  [7:0]  in_data  = 8'd0;
    reg         in_valid = 1'b0;
    wire        m_valid;
    reg         m_ready  = 1'b1;
    wire [31:0] m_seq, m_size, m_secid, m_rptseq;
    wire [63:0] m_px9;
    wire [7:0]  m_side;
    wire [15:0] msg_count, err_count, gap_count, drop_count;

    mdp_parser dut (
        .clk(clk), .in_data(in_data), .in_valid(in_valid),
        .m_valid(m_valid), .m_ready(m_ready),
        .m_seq(m_seq), .m_px9(m_px9), .m_size(m_size),
        .m_secid(m_secid), .m_rptseq(m_rptseq), .m_side(m_side),
        .msg_count(msg_count), .err_count(err_count),
        .gap_count(gap_count), .drop_count(drop_count)
    );

    integer n_msgs, n_bytes, exp_err, exp_gap;
    integer i;
    integer k      = 0;
    integer errors = 0;
    integer base;

    // 每輸出一筆訊息，就跟 Python 的預期值比對
    always @(posedge clk) begin
        if (m_valid && m_ready) begin
            base = 4 + 5 * k;
            if (m_seq  !== expv[base] ||
                m_px9  !== {expv[base+2], expv[base+1]} ||
                m_size !== expv[base+3] ||
                m_side !== expv[base+4][7:0]) begin
                errors = errors + 1;
                $display("FAIL msg #%0d: seq=%0d px9=%0d size=%0d side=%0d",
                         k, m_seq, m_px9, m_size, m_side);
            end
            k = k + 1;
        end
    end

    initial begin
        $readmemh(STIM_FILE, stim);
        $readmemh(EXPECT_FILE, expv);
        n_msgs  = expv[0];
        n_bytes = expv[1];
        exp_err = expv[2];
        exp_gap = expv[3];
        $display("stimulus: %0d bytes, expecting %0d messages", n_bytes, n_msgs);

        #100;
        // 每個 byte 間隔 10 個時脈，模擬 UART 一個一個送進來
        for (i = 0; i < n_bytes; i = i + 1) begin
            @(negedge clk);
            in_data  = stim[i];
            in_valid = 1'b1;
            @(negedge clk);
            in_valid = 1'b0;
            repeat (8) @(negedge clk);
        end
        repeat (20) @(negedge clk);

        $display("messages: got %0d / expected %0d", k, n_msgs);
        $display("errors:   got %0d / expected %0d", err_count, exp_err);
        $display("gaps:     got %0d / expected %0d", gap_count, exp_gap);

        if (errors == 0 && k == n_msgs && err_count == exp_err &&
            gap_count == exp_gap && drop_count == 0)
            $display("PASS: parser matches Python reference model");
        else
            $display("FAILED");
        $finish;
    end
endmodule
