`timescale 1ns / 1ps

module tb_vwap;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    localparam PRICE_FILE = "C:/fpga/sma_stim.mem";
    localparam SIZE_FILE  = "C:/fpga/vwap_size.mem";
    localparam ABOVE_FILE = "C:/fpga/vwap_above.mem";
    localparam PV_FILE    = "C:/fpga/vwap_pv.mem";
    localparam V_FILE     = "C:/fpga/vwap_v.mem";
    localparam integer N_TICKS = 500;

    reg [47:0] prices    [0:N_TICKS-1];
    reg [15:0] sizes     [0:N_TICKS-1];
    reg        exp_above [0:N_TICKS-1];
    reg [79:0] exp_pv    [0:N_TICKS-1];
    reg [31:0] exp_v     [0:N_TICKS-1];

    reg         in_valid = 1'b0;
    reg  [47:0] in_px    = 48'd0;
    reg  [15:0] in_size  = 16'd0;
    wire        out_valid, above;
    wire [79:0] pv_sum;
    wire [31:0] v_sum;

    vwap dut (.clk(clk), .in_valid(in_valid), .in_px(in_px), .in_size(in_size),
              .out_valid(out_valid), .above(above), .pv_sum(pv_sum), .v_sum(v_sum));

    integer i;
    integer k = 0, errors = 0, n_above = 0;
    integer cyc = 0, start_cyc = 0, latency = -1;

    always @(posedge clk) begin
        if (in_valid) start_cyc = cyc;
        if (out_valid && latency < 0) latency = cyc - start_cyc;

        if (out_valid) begin
            if (above !== exp_above[k] || pv_sum !== exp_pv[k] || v_sum !== exp_v[k]) begin
                errors = errors + 1;
                $display("FAIL #%0d: above=%b (exp %b)  v_sum=%0d (exp %0d)",
                         k, above, exp_above[k], v_sum, exp_v[k]);
            end
            if (above) n_above = n_above + 1;
            k = k + 1;
        end
        cyc = cyc + 1;
    end

    initial begin
        $readmemh(PRICE_FILE, prices);
        $readmemh(SIZE_FILE,  sizes);
        $readmemh(ABOVE_FILE, exp_above);
        $readmemh(PV_FILE,    exp_pv);
        $readmemh(V_FILE,     exp_v);

        #100;
        for (i = 0; i < N_TICKS; i = i + 1) begin
            @(negedge clk);
            in_px    = prices[i];
            in_size  = sizes[i];
            in_valid = 1'b1;
            @(negedge clk);
            in_valid = 1'b0;
            repeat (18) @(negedge clk);
        end
        repeat (10) @(negedge clk);

        $display("VWAP: %0d outputs, %0d ticks above VWAP, total volume %0d", k, n_above, v_sum);
        $display("latency: %0d clock cycles (tick in -> above/below out)", latency);
        if (errors == 0 && k == N_TICKS)
            $display("PASS: VWAP comparator matches Python reference");
        else
            $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
