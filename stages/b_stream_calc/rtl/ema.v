// 指數移動平均，α = 2^-K
// ema += (price - ema) >>> K，1 個時脈完成，不需要乘法器和記憶體
module ema #(
    parameter integer K = 4,
    parameter integer W = 48              // 價格寬度（PRICE9）
)(
    input  wire          clk,
    input  wire          in_valid,
    input  wire [W-1:0]  in_px,
    output reg           out_valid = 1'b0,
    output reg  [W-1:0]  out_ema   = 0
);
    reg init = 1'b0;                      // 是否已用第一筆初始化

    // 多 1 個位元當符號位，避免溢位
    wire signed [W:0] diff = $signed({1'b0, in_px}) - $signed({1'b0, out_ema});
    wire signed [W:0] step = diff >>> K;                  // 算術右移 = 乘以 α
    wire signed [W:0] nxt  = $signed({1'b0, out_ema}) + step;

    always @(posedge clk) begin
        out_valid <= in_valid;
        if (in_valid) begin
            if (!init) begin
                out_ema <= in_px;         // 第一筆直接當初始值
                init    <= 1'b1;
            end else begin
                out_ema <= nxt[W-1:0];
            end
        end
    end
endmodule
