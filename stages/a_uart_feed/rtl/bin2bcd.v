// Double Dabble：W 位元二進位 → D 位數 BCD，每個時脈處理 1 位元，共 W 個時脈
module bin2bcd #(
    parameter integer W = 64,
    parameter integer D = 20
)(
    input  wire           clk,
    input  wire           start,          // 一個時脈的脈衝：開始轉換 bin
    input  wire [W-1:0]   bin,
    output reg            busy = 1'b0,
    output reg            done = 1'b0,    // 轉換完成時輸出一個時脈的脈衝
    output reg  [4*D-1:0] bcd  = 0        // bcd[3:0] 是個位數
);
    reg [W-1:0]   sh  = 0;
    reg [4*D-1:0] acc = 0;
    reg [$clog2(W+1)-1:0] n = 0;

    // 每一位數 ≥ 5 就加 3
    reg [4*D-1:0] adj;
    integer j;
    always @(*) begin
        adj = acc;
        for (j = 0; j < D; j = j + 1)
            if (adj[4*j +: 4] >= 4'd5)
                adj[4*j +: 4] = adj[4*j +: 4] + 4'd3;
    end

    // 調整後整串左移 1 位
    wire [4*D+W-1:0] nxt = {adj, sh} << 1;

    always @(posedge clk) begin
        done <= 1'b0;
        if (start && !busy) begin
            sh   <= bin;
            acc  <= 0;
            n    <= W;
            busy <= 1'b1;
        end else if (busy) begin
            acc <= nxt[W +: 4*D];
            sh  <= nxt[W-1:0];
            n   <= n - 1'b1;
            if (n == 1) begin
                bcd  <= nxt[W +: 4*D];
                busy <= 1'b0;
                done <= 1'b1;
            end
        end
    end
endmodule
