// BBO 回報編碼器：22 bytes，大端序（高位元組先送）
module bbo_tx (
    input  wire         clk,
    input  wire         s_valid,
    output wire         s_ready,
    input  wire [159:0] payload,          // {seq, bid_px, bid_qty, ask_px, ask_qty}

    output reg  [7:0]   tx_data  = 8'd0,
    output reg          tx_start = 1'b0,
    input  wire         tx_busy
);
    localparam [7:0]  SYNC = 8'h5B;
    localparam integer N   = 22;

    reg [7:0] chk;
    integer i;
    always @(*) begin
        chk = 8'd0;
        for (i = 0; i < 20; i = i + 1)
            chk = chk ^ payload[8*i +: 8];
    end

    reg [8*N-1:0] buffer    = 0;
    reg [4:0]     remaining = 5'd0;
    reg           sending   = 1'b0;

    assign s_ready = !sending;

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (s_valid && s_ready) begin
            buffer    <= {SYNC, payload, chk};     // Sync 在最高位，最先送出
            remaining <= N;
            sending   <= 1'b1;
        end else if (sending && !tx_busy && !tx_start) begin
            tx_data   <= buffer[8*N-1 -: 8];        // 大端序：從最高位元組開始送
            tx_start  <= 1'b1;
            buffer    <= buffer << 8;
            remaining <= remaining - 1'b1;
            if (remaining == 1) sending <= 1'b0;
        end
    end
endmodule
