`timescale 1ns / 1ps

module tb_itch;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam STIM_FILE   = "C:/fpga/itch_stim.mem";
    localparam EXPECT_FILE = "C:/fpga/itch_expect.mem";

    reg [7:0]  stim [0:131071];
    reg [31:0] expv [0:32767];

    reg  [7:0]  in_data  = 8'd0;
    reg         in_valid = 1'b0;
    wire        m_valid;
    wire [7:0]  m_type, m_side;
    wire [63:0] m_ref;
    wire [31:0] m_shares, m_price;
    wire [15:0] msg_count, err_count;

    itch_parser dut (
        .clk(clk), .in_data(in_data), .in_valid(in_valid),
        .m_valid(m_valid), .m_type(m_type), .m_ref(m_ref), .m_side(m_side),
        .m_shares(m_shares), .m_price(m_price),
        .msg_count(msg_count), .err_count(err_count)
    );

    integer n_msgs, n_bytes, exp_err;
    integer i, base;
    integer k = 0, errors = 0;
    integer nA = 0, nE = 0, nX = 0, nD = 0;

    always @(posedge clk) begin
        if (m_valid) begin
            base = 3 + 6 * k;
            if (m_type   !== expv[base][7:0] ||
                m_ref    !== {expv[base+1], expv[base+2]} ||
                m_side   !== expv[base+3][7:0] ||
                m_shares !== expv[base+4] ||
                m_price  !== expv[base+5]) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("FAIL msg #%0d: type=%c ref=%0d side=%h shares=%0d price=%0d",
                             k, m_type, m_ref, m_side, m_shares, m_price);
            end
            case (m_type)
                "A": nA = nA + 1;
                "E": nE = nE + 1;
                "X": nX = nX + 1;
                "D": nD = nD + 1;
            endcase
            k = k + 1;
        end
    end

    initial begin
        $readmemh(STIM_FILE,   stim);
        $readmemh(EXPECT_FILE, expv);
        n_msgs  = expv[0];
        n_bytes = expv[1];
        exp_err = expv[2];
        $display("stimulus: %0d bytes, expecting %0d messages", n_bytes, n_msgs);

        #100;
        // 每個時脈送一個 byte，完全不停
        for (i = 0; i < n_bytes; i = i + 1) begin
            @(negedge clk);
            in_data  = stim[i];
            in_valid = 1'b1;
        end
        @(negedge clk);
        in_valid = 1'b0;
        repeat (10) @(negedge clk);

        $display("parsed: A=%0d E=%0d X=%0d D=%0d (total %0d / expected %0d)",
                 nA, nE, nX, nD, k, n_msgs);
        $display("errors: got %0d / expected %0d", err_count, exp_err);
        if (errors == 0 && k == n_msgs && err_count == exp_err)
            $display("PASS: ITCH parser matches Python reference");
        else
            $display("FAILED: %0d field mismatches", errors);
        $finish;
    end
endmodule
