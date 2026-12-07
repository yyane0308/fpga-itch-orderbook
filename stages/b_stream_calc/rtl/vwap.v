// VWAP 比較器：判斷價格是否高於 VWAP，完全不做除法
// price > Σ(p×v)/Σv  ⟺  price × Σv > Σ(p×v)
module vwap #(
    parameter integer W  = 48,            // 價格寬度（PRICE9）
    parameter integer VW = 16,            // 數量寬度
    parameter integer SW = 32             // 累積數量寬度
)(
    input  wire             clk,
    input  wire             in_valid,
    input  wire [W-1:0]     in_px,
    input  wire [VW-1:0]    in_size,
    output reg              out_valid = 1'b0,
    output reg              above     = 1'b0,   // 1：價格 > VWAP
    output reg  [W+SW-1:0]  pv_sum    = 0,      // Σ(p×v)
    output reg  [SW-1:0]    v_sum     = 0       // Σv
);
    // 第 1 級：p × v（DSP48）
    reg            v1  = 1'b0;
    reg [W-1:0]    p1  = 0;
    reg [VW-1:0]   s1  = 0;
    reg [W+VW-1:0] pv1 = 0;

    // 第 2 級：累加
    reg            v2 = 1'b0;
    reg [W-1:0]    p2 = 0;

    // 第 3 級：p × Σv（DSP48）
    reg            v3  = 1'b0;
    reg [W+SW-1:0] lhs = 0;          // p × Σv
    reg [W+SW-1:0] rhs = 0;          // Σ(p×v)

    always @(posedge clk) begin
        // 第 1 級
        v1 <= in_valid;
        if (in_valid) begin
            p1  <= in_px;
            s1  <= in_size;
            pv1 <= in_px * in_size;
        end

        // 第 2 級
        v2 <= v1;
        if (v1) begin
            pv_sum <= pv_sum + pv1;
            v_sum  <= v_sum  + s1;
            p2     <= p1;
        end

        // 第 3 級（用的是第 2 級剛更新完的總和）
        v3 <= v2;
        if (v2) begin
            lhs <= p2 * v_sum;
            rhs <= pv_sum;
        end

        // 第 4 級
        out_valid <= v3;
        if (v3) above <= (lhs > rhs);
    end
endmodule
