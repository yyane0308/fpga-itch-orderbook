// 下單訊息編碼器：17 bytes，小端序
module order_tx (
    input  wire        clk,
    input  wire        s_valid,
    output wire        s_ready,
    input  wire [7:0]  side,
    input  wire [31:0] seq,
    input  wire [63:0] px9,
    input  wire [15:0] latency,

    output reg  [7:0]  tx_data  = 8'd0,
    output reg         tx_start = 1'b0,
    input  wire        tx_busy
);
    localparam [7:0]  SYNC = 8'hC3;
    localparam integer N   = 17;

    wire [119:0] payload = {latency, px9, seq, side};     // 15 bytes，side 最先送

    reg [7:0] chk;
    integer i;
    always @(*) begin
        chk = 8'd0;
        for (i = 0; i < 15; i = i + 1)
            chk = chk ^ payload[8*i +: 8];
    end

    reg [8*N-1:0] buffer    = 0;
    reg [4:0]     remaining = 5'd0;
    reg           sending   = 1'b0;

    assign s_ready = !sending;

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (s_valid && s_ready) begin
            buffer    <= {chk, payload, SYNC};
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
