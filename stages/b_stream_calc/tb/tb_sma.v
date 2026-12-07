`timescale 1ns / 1ps

module tb_sma;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam PRICE_FILE = "C:/fpga/sma_stim.mem";
    localparam FAST_FILE  = "C:/fpga/sma_fast.mem";
    localparam SLOW_FILE  = "C:/fpga/sma_slow.mem";
    localparam integer N_TICKS = 500;

    reg [47:0] prices   [0:N_TICKS-1];
    reg [47:0] exp_fast [0:N_TICKS-1];
    reg [47:0] exp_slow [0:N_TICKS-1];

    reg         in_valid = 1'b0;
    reg  [47:0] in_px    = 48'd0;
    wire        f_valid, s_valid, f_warm, s_warm;
    wire [47:0] f_sma, s_sma;

    sma #(.LOG2N(3)) u_fast (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                             .out_valid(f_valid), .out_sma(f_sma), .warm(f_warm));
    sma #(.LOG2N(5)) u_slow (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                             .out_valid(s_valid), .out_sma(s_sma), .warm(s_warm));

    integer i;
    integer kf = 0, ks = 0, errors = 0;
    integer cyc = 0, start_cyc = 0, latency = -1;

    // 比對結果、量測延遲
    always @(posedge clk) begin
        if (in_valid) start_cyc = cyc;
        if (f_valid && latency < 0) latency = cyc - start_cyc;

        if (f_valid) begin
            if (f_sma !== exp_fast[kf]) begin
                errors = errors + 1;
                $display("FAIL fast #%0d: got %0d expected %0d", kf, f_sma, exp_fast[kf]);
            end
            kf = kf + 1;
        end
        if (s_valid) begin
            if (s_sma !== exp_slow[ks]) begin
                errors = errors + 1;
                $display("FAIL slow #%0d: got %0d expected %0d", ks, s_sma, exp_slow[ks]);
            end
            ks = ks + 1;
        end
        cyc = cyc + 1;
    end

    initial begin
        $readmemh(PRICE_FILE, prices);
        $readmemh(FAST_FILE,  exp_fast);
        $readmemh(SLOW_FILE,  exp_slow);

        #100;
        for (i = 0; i < N_TICKS; i = i + 1) begin
            @(negedge clk);
            in_px    = prices[i];
            in_valid = 1'b1;
            @(negedge clk);
            in_valid = 1'b0;
            repeat (18) @(negedge clk);
        end
        repeat (10) @(negedge clk);

        $display("fast SMA(8):  %0d outputs, warm=%b", kf, f_warm);
        $display("slow SMA(32): %0d outputs, warm=%b", ks, s_warm);
        $display("latency: %0d clock cycles (tick in -> SMA out)", latency);
        if (errors == 0 && kf == N_TICKS && ks == N_TICKS)
            $display("PASS: both SMAs match Python reference");
        else
            $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
