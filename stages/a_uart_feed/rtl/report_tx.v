// 回報編碼器：收下一筆解析結果，編成 27 bytes 的回報封包，逐 byte 交給 uart_tx
module report_tx (
    input  wire        clk,

    // 輸入：解析後的訊息（AXI-Stream 風格）
    input  wire        s_valid,
    output wire        s_ready,
    input  wire [31:0] seq,
    input  wire [63:0] px9,
    input  wire [31:0] size,
    input  wire [31:0] secid,
    input  wire [31:0] rptseq,
    input  wire [7:0]  side,

    // 輸出：接到 uart_tx
    output reg  [7:0]  tx_data  = 8'd0,
    output reg         tx_start = 1'b0,
    input  wire        tx_busy
);
    localparam [7:0]  SYNC = 8'h5A;
    localparam integer N   = 27;

    // 小端序：把欄位由低到高串起來，第 1 個 byte 就在最低位
    wire [199:0] payload = {side, rptseq, secid, size, px9, seq};   // 25 bytes

    reg [7:0] chk;
    integer i;
    always @(*) begin
        chk = 8'd0;
        for (i = 0; i < 25; i = i + 1)
            chk = chk ^ payload[8*i +: 8];
    end

    reg [8*N-1:0] buffer    = 0;
    reg [4:0]     remaining = 5'd0;
    reg           sending   = 1'b0;

    assign s_ready = !sending;      // 正在送的時候不能收新的

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (s_valid && s_ready) begin
            buffer    <= {chk, payload, SYNC};    // Sync 在最低位，最先送出
            remaining <= N;
            sending   <= 1'b1;
        end else if (sending && !tx_busy && !tx_start) begin
            tx_data   <= buffer[7:0];
            tx_start  <= 1'b1;
            buffer    <= buffer >> 8;
            remaining <= remaining - 1'b1;
            if (remaining == 1) sending <= 1'b0;
        end
    end
endmodule
