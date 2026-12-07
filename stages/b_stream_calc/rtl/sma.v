// N 期簡單移動平均，N = 2^LOG2N
// BRAM 環形緩衝區 + running sum，固定 3 個時脈延遲
// 假設：輸入之間至少間隔 2 個時脈（行情間隔是毫秒等級，遠遠足夠）
module sma #(
    parameter integer LOG2N = 5,
    parameter integer W     = 48         // 價格寬度（PRICE9）
)(
    input  wire          clk,
    input  wire          in_valid,
    input  wire [W-1:0]  in_px,
    output reg           out_valid = 1'b0,
    output reg  [W-1:0]  out_sma   = 0,
    output reg           warm      = 1'b0   // 已收滿 N 筆
);
    localparam integer N = 1 << LOG2N;

    // ---------- 環形緩衝區（BRAM），初始全 0 ----------
    (* ram_style = "block" *) reg [W-1:0] ring [0:N-1];
    integer i;
    initial for (i = 0; i < N; i = i + 1) ring[i] = 0;

    reg  [LOG2N-1:0] ptr    = 0;
    reg  [W-1:0]     oldest = 0;
    reg              we     = 1'b0;
    reg  [W-1:0]     wdata  = 0;
    always @(posedge clk) begin           // BRAM：同步讀、同步寫
        oldest <= ring[ptr];
        if (we) ring[ptr] <= wdata;
    end

    // ---------- pipeline ----------
    reg [W+LOG2N-1:0] sum   = 0;          // 總和要多 LOG2N 位元才不會溢位
    reg [LOG2N:0]     count = 0;
    reg [W-1:0]       px_d  = 0;
    reg               v1 = 1'b0, v2 = 1'b0;

    always @(posedge clk) begin
        // 第 1 級：BRAM 讀出最舊的價格（上面那段），同時暫存新價格
        v1   <= in_valid;
        px_d <= in_px;

        // 第 2 級：更新總和、寫入新價格、指標前進
        v2 <= v1;
        we <= 1'b0;
        if (v1) begin
            sum   <= sum + px_d - oldest;
            we    <= 1'b1;
            wdata <= px_d;
        end
        if (we) ptr <= ptr + 1'b1;        // 寫完再移動指標

        // 第 3 級：右移 = 除以 N
        out_valid <= v2;
        if (v2) begin
            out_sma <= sum[W+LOG2N-1:LOG2N];
            if (count != N) count <= count + 1'b1;
            warm <= (count >= N - 1);
        end
    end
endmodule
