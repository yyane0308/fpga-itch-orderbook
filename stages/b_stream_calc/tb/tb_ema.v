`timescale 1ns / 1ps

module tb_ema;
    reg clk = 1'b0;
    always #5 clk = ~clk;
    localparam PRICE_FILE = "C:/fpga/sma_stim.mem";
    localparam FAST_FILE  = "C:/fpga/ema_fast.mem";
    localparam SLOW_FILE  = "C:/fpga/ema_slow.mem";
    localparam integer N_TICKS = 500;

    reg [47:0] prices   [0:N_TICKS-1];
    reg [47:0] exp_fast [0:N_TICKS-1];
    reg [47:0] exp_slow [0:N_TICKS-1];

    reg         in_valid = 1'b0;
    reg  [47:0] in_px    = 48'd0;
    wire        f_valid, s_valid;
    wire [47:0] f_ema, s_ema;

    ema #(.K(2)) u_fast (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                         .out_valid(f_valid), .out_ema(f_ema));
    ema #(.K(4)) u_slow (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                         .out_valid(s_valid), .out_ema(s_ema));

    integer i;
    integer kf = 0, ks = 0, errors = 0;
    integer cyc = 0, start_cyc = 0, latency = -1;

    always @(posedge clk) begin
        if (in_valid) start_cyc = cyc;
        if (f_valid && latency < 0) latency = cyc - start_cyc;

        if (f_valid) begin
            if (f_ema !== exp_fast[kf]) begin
                errors = errors + 1;
                $display("FAIL fast #%0d: got %0d expected %0d", kf, f_ema, exp_fast[kf]);
            end
            kf = kf + 1;
        end
        if (s_valid) begin
            if (s_ema !== exp_slow[ks]) begin
                errors = errors + 1;
                $display("FAIL slow #%0d: got %0d expected %0d", ks, s_ema, exp_slow[ks]);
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

        $display("fast EMA(1/4):  %0d outputs", kf);
        $display("slow EMA(1/16): %0d outputs", ks);
        $display("latency: %0d clock cycle(s) (tick in -> EMA out)", latency);
        if (errors == 0 && kf == N_TICKS && ks == N_TICKS)
            $display("PASS: both EMAs match Python reference");
        else
            $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
