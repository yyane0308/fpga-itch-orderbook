// 策略：EMA 交叉 + VWAP 濾網
// 買：快線由下往上穿過慢線，且價格 > VWAP
// 賣：快線由上往下穿過慢線，且價格 < VWAP
module strategy #(
    parameter integer K_FAST = 2,
    parameter integer K_SLOW = 4,
    parameter integer WARMUP = 16,
    parameter integer W      = 48
)(
    input  wire          clk,
    input  wire          in_valid,
    input  wire [W-1:0]  in_px,
    input  wire [15:0]   in_size,
    input  wire [31:0]   in_seq,

    output reg           sig_valid = 1'b0,
    output reg  [7:0]    sig_side  = 8'd0,     // 1 = 買，2 = 賣
    output reg  [31:0]   sig_seq   = 32'd0,
    output reg  [W-1:0]  sig_px    = 0
);
    // ---------- 計算模組 ----------
    wire         f_valid, s_valid;
    wire [W-1:0] ema_f, ema_s;
    ema #(.K(K_FAST), .W(W)) u_fast (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                                     .out_valid(f_valid), .out_ema(ema_f));
    ema #(.K(K_SLOW), .W(W)) u_slow (.clk(clk), .in_valid(in_valid), .in_px(in_px),
                                     .out_valid(s_valid), .out_ema(ema_s));

    wire          v_valid, above;
    wire [W+31:0] pv_sum;
    wire [31:0]   v_sum;
    vwap #(.W(W)) u_vwap (.clk(clk), .in_valid(in_valid), .in_px(in_px), .in_size(in_size),
                          .out_valid(v_valid), .above(above), .pv_sum(pv_sum), .v_sum(v_sum));

    // 這筆 tick 的序號和價格先存著，等 VWAP（最慢，4 cycles）算完一起用
    reg [31:0]  seq_l = 32'd0;
    reg [W-1:0] px_l  = 0;
    always @(posedge clk)
        if (in_valid) begin
            seq_l <= in_seq;
            px_l  <= in_px;
        end

    // ---------- 交叉偵測 ----------
    wire       up      = (ema_f > ema_s);    // EMA 只要 1 cycle，VWAP 好的時候早就算完了
    reg        prev_up = 1'b0;
    reg [15:0] count   = 16'd0;

    always @(posedge clk) begin
        sig_valid <= 1'b0;
        if (v_valid) begin
            if (count >= WARMUP) begin
                if (up && !prev_up && above) begin
                    sig_valid <= 1'b1;  sig_side <= 8'd1;
                    sig_seq   <= seq_l; sig_px   <= px_l;
                end else if (!up && prev_up && !above) begin
                    sig_valid <= 1'b1;  sig_side <= 8'd2;
                    sig_seq   <= seq_l; sig_px   <= px_l;
                end
            end
            prev_up <= up;
            if (count != 16'hFFFF) count <= count + 1'b1;
        end
    end
endmodule
