`timescale 1ns / 1ps

module tb_strategy;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam PX_FILE    = "C:/fpga/strat_px.mem";
    localparam SIZE_FILE  = "C:/fpga/strat_size.mem";
    localparam SEQ_FILE   = "C:/fpga/strat_seq.mem";
    localparam ORDER_FILE = "C:/fpga/strat_orders.mem";
    localparam integer N_TICKS = 1000;

    reg [47:0] px  [0:N_TICKS-1];
    reg [15:0] sz  [0:N_TICKS-1];
    reg [31:0] sq  [0:N_TICKS-1];
    reg [31:0] ord [0:4095];

    reg         in_valid = 1'b0;
    reg  [47:0] in_px    = 48'd0;
    reg  [15:0] in_size  = 16'd0;
    reg  [31:0] in_seq   = 32'd0;
    wire        sig_valid;
    wire [7:0]  sig_side;
    wire [31:0] sig_seq;
    wire [47:0] sig_px;

    strategy dut (
        .clk(clk), .in_valid(in_valid), .in_px(in_px), .in_size(in_size), .in_seq(in_seq),
        .sig_valid(sig_valid), .sig_side(sig_side), .sig_seq(sig_seq), .sig_px(sig_px)
    );

    integer i, n_exp;
    integer k = 0, errors = 0, n_buy = 0, n_sell = 0;
    integer cyc = 0, start_cyc = 0, latency = -1, lat_bad = 0;

    always @(posedge clk) begin
        if (in_valid) start_cyc = cyc;

        if (sig_valid) begin
            // 延遲必須固定
            if (latency < 0)                      latency = cyc - start_cyc;
            else if (cyc - start_cyc != latency)  lat_bad = lat_bad + 1;

            // 跟 Python 預期的下單逐筆比對
            if (k >= n_exp ||
                sig_side !== ord[1 + 4*k][7:0] ||
                sig_seq  !== ord[2 + 4*k] ||
                sig_px   !== {ord[4 + 4*k][15:0], ord[3 + 4*k]}) begin
                errors = errors + 1;
                $display("FAIL order #%0d: side=%0d seq=%0d", k, sig_side, sig_seq);
            end
            if (sig_side == 8'd1) n_buy = n_buy + 1;
            else                  n_sell = n_sell + 1;
            k = k + 1;
        end
        cyc = cyc + 1;
    end

    initial begin
        $readmemh(PX_FILE,    px);
        $readmemh(SIZE_FILE,  sz);
        $readmemh(SEQ_FILE,   sq);
        $readmemh(ORDER_FILE, ord);
        n_exp = ord[0];

        #100;
        for (i = 0; i < N_TICKS; i = i + 1) begin
            @(negedge clk);
            in_px    = px[i];
            in_size  = sz[i];
            in_seq   = sq[i];
            in_valid = 1'b1;
            @(negedge clk);
            in_valid = 1'b0;
            repeat (18) @(negedge clk);
        end
        repeat (10) @(negedge clk);

        $display("orders: got %0d (%0d buy, %0d sell), expected %0d", k, n_buy, n_sell, n_exp);
        $display("latency: %0d clock cycles, varied %0d times", latency, lat_bad);
        if (errors == 0 && k == n_exp && lat_bad == 0)
            $display("PASS: strategy matches Python reference");
        else
            $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
