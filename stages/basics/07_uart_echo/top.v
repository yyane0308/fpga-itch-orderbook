// UART 接收：起始位元中央開始，每 CLKS_PER_BIT 取樣一次
module uart_rx #(
    parameter integer CLKS_PER_BIT = 868     // 100 MHz / 115200
)(
    input  wire       clk,
    input  wire       rx,                    // 序列輸入（閒置為 1）
    output reg  [7:0] data  = 8'd0,
    output reg        valid = 1'b0           // 收到一個位元組時，輸出一個時脈的脈衝
);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

    // 同步器（閒置為 1，所以初值設 1）
    reg [1:0] sync = 2'b11;
    always @(posedge clk) sync <= {sync[0], rx};
    wire rx_s = sync[1];

    reg [1:0] state   = IDLE;
    reg [$clog2(CLKS_PER_BIT)-1:0] cnt = 0;
    reg [2:0] bit_idx = 3'd0;
    reg [7:0] shift   = 8'd0;

    always @(posedge clk) begin
        valid <= 1'b0;
        case (state)
            IDLE: begin
                cnt     <= 0;
                bit_idx <= 0;
                if (rx_s == 1'b0) state <= START;            // 偵測到起始位元
            end
            START: begin                                     // 等半個位元，走到起始位元正中央
                if (cnt == CLKS_PER_BIT/2 - 1) begin
                    cnt   <= 0;
                    state <= (rx_s == 1'b0) ? DATA : IDLE;   // 還是 0 才算數，否則當雜訊
                end else cnt <= cnt + 1'b1;
            end
            DATA: begin                                      // 每隔一個位元時間取樣一次
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    shift <= {rx_s, shift[7:1]};             // LSB 先到，從左邊推入
                    if (bit_idx == 3'd7) state <= STOP;
                    else                 bit_idx <= bit_idx + 1'b1;
                end else cnt <= cnt + 1'b1;
            end
            STOP: begin
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    state <= IDLE;
                    if (rx_s == 1'b1) begin                  // 停止位元必須是 1
                        data  <= shift;
                        valid <= 1'b1;
                    end
                end else cnt <= cnt + 1'b1;
            end
        endcase
    end
endmodule

// UART 傳送：start 脈衝來時，依序送出 起始、8 個資料、停止 位元
module uart_tx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       start,                 // 一個時脈的脈衝：開始送出 data
    output reg        tx = 1'b1,             // 序列輸出（閒置為 1）
    output wire       busy
);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

    reg [1:0] state   = IDLE;
    reg [$clog2(CLKS_PER_BIT)-1:0] cnt = 0;
    reg [2:0] bit_idx = 3'd0;
    reg [7:0] shift   = 8'd0;

    assign busy = (state != IDLE);

    always @(posedge clk) begin
        case (state)
            IDLE: begin
                tx      <= 1'b1;
                cnt     <= 0;
                bit_idx <= 0;
                if (start) begin
                    shift <= data;
                    state <= START;
                end
            end
            START: begin
                tx <= 1'b0;
                if (cnt == CLKS_PER_BIT - 1) begin cnt <= 0; state <= DATA; end
                else cnt <= cnt + 1'b1;
            end
            DATA: begin
                tx <= shift[0];
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    shift <= {1'b0, shift[7:1]};
                    if (bit_idx == 3'd7) state <= STOP;
                    else                 bit_idx <= bit_idx + 1'b1;
                end else cnt <= cnt + 1'b1;
            end
            STOP: begin
                tx <= 1'b1;
                if (cnt == CLKS_PER_BIT - 1) begin cnt <= 0; state <= IDLE; end
                else cnt <= cnt + 1'b1;
            end
        endcase
    end
endmodule

module top (
    input  wire        CLK100MHZ,
    input  wire        UART_TXD_IN,          // 電腦 → FPGA
    output wire        UART_RXD_OUT,         // FPGA → 電腦
    output reg  [15:0] LED = 16'd0
);
    wire [7:0] rx_data;
    wire       rx_valid;

    uart_rx u_rx (.clk(CLK100MHZ), .rx(UART_TXD_IN),
                  .data(rx_data), .valid(rx_valid));

    // 1 位元組緩衝：TX 還在忙時先暫存，等它空閒再送
    reg [7:0] pend_data = 8'd0;
    reg       pend      = 1'b0;
    reg       tx_start  = 1'b0;
    wire      tx_busy;

    always @(posedge CLK100MHZ) begin
        tx_start <= 1'b0;
        if (rx_valid) begin
            pend_data <= rx_data;            // 收到新字元，先存起來
            pend      <= 1'b1;
        end else if (pend && !tx_busy && !tx_start) begin
            tx_start  <= 1'b1;               // TX 空閒了才送出
            pend      <= 1'b0;
        end
    end

    uart_tx u_tx (.clk(CLK100MHZ), .data(pend_data), .start(tx_start),
                  .tx(UART_RXD_OUT), .busy(tx_busy));

    // LED7–0：最後收到的字元；LED15–8：收到的字元數
    always @(posedge CLK100MHZ)
        if (rx_valid) LED <= {LED[15:8] + 8'd1, rx_data};
endmodule
