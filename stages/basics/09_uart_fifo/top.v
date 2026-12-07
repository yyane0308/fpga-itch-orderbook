// ==================== UART 接收 ====================
module uart_rx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data  = 8'd0,
    output reg        valid = 1'b0
);
    localparam [1:0] IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;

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
                if (rx_s == 1'b0) state <= START;
            end
            START: begin
                if (cnt == CLKS_PER_BIT/2 - 1) begin
                    cnt   <= 0;
                    state <= (rx_s == 1'b0) ? DATA : IDLE;
                end else cnt <= cnt + 1'b1;
            end
            DATA: begin
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    shift <= {rx_s, shift[7:1]};
                    if (bit_idx == 3'd7) state <= STOP;
                    else                 bit_idx <= bit_idx + 1'b1;
                end else cnt <= cnt + 1'b1;
            end
            STOP: begin
                if (cnt == CLKS_PER_BIT - 1) begin
                    cnt   <= 0;
                    state <= IDLE;
                    if (rx_s == 1'b1) begin
                        data  <= shift;
                        valid <= 1'b1;
                    end
                end else cnt <= cnt + 1'b1;
            end
        endcase
    end
endmodule

// ==================== UART 傳送 ====================
module uart_tx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       start,
    output reg        tx = 1'b1,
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

// ==================== 頂層 ====================
module top #(
    parameter integer RX_CPB = 868,     // 100 MHz / 115200
    parameter integer TX_CPB = 1736     // 200 MHz / 115200
)(
    input  wire        CLK100MHZ,
    input  wire        UART_TXD_IN,     // 電腦 → FPGA
    output wire        UART_RXD_OUT,    // FPGA → 電腦
    output wire [15:0] LED
);
    // ---------- 時脈 ----------
    wire clk100, clk200, locked;
    clk_wiz_0 u_clk (
        .clk_in1 (CLK100MHZ),
        .clk_out1(clk100),
        .clk_out2(clk200),
        .locked  (locked)
    );

    // ---------- FIFO 重置：MMCM 鎖定後再維持 64 個時脈 ----------
    reg [5:0] rst_cnt  = 6'd0;
    reg       fifo_rst = 1'b1;
    always @(posedge clk100) begin
        if (!locked) begin
            rst_cnt  <= 6'd0;
            fifo_rst <= 1'b1;
        end else if (rst_cnt != 6'h3F) begin
            rst_cnt  <= rst_cnt + 1'b1;
        end else begin
            fifo_rst <= 1'b0;
        end
    end

    // ---------- 100 MHz：UART 接收，寫入 FIFO ----------
    wire [7:0] rx_data;
    wire       rx_valid;
    uart_rx #(.CLKS_PER_BIT(RX_CPB)) u_rx (
        .clk(clk100), .rx(UART_TXD_IN), .data(rx_data), .valid(rx_valid)
    );

    wire full, wr_rst_busy;
    wire wr_en = rx_valid && !full && !wr_rst_busy;

    // ---------- 非同步 FIFO：唯一跨越兩個時脈域的地方 ----------
    wire [7:0] dout;
    wire       empty, rd_rst_busy;
    reg        rd_en = 1'b0;

    fifo_generator_0 u_fifo (
        .rst        (fifo_rst),
        .wr_clk     (clk100),
        .rd_clk     (clk200),
        .din        (rx_data),
        .wr_en      (wr_en),
        .rd_en      (rd_en),
        .dout       (dout),
        .full       (full),
        .empty      (empty),
        .wr_rst_busy(wr_rst_busy),
        .rd_rst_busy(rd_rst_busy)
    );

    // ---------- 200 MHz：從 FIFO 取字元，轉大寫，送出兩次 ----------
    function [7:0] upper(input [7:0] c);
        upper = (c >= "a" && c <= "z") ? c - 8'd32 : c;
    endfunction

    reg       tx_start = 1'b0;
    reg [7:0] tx_data  = 8'd0;
    reg       second   = 1'b0;      // 0：準備送第一次，1：準備送第二次
    wire      tx_busy;

    always @(posedge clk200) begin
        tx_start <= 1'b0;
        rd_en    <= 1'b0;
        if (!empty && !rd_rst_busy && !tx_busy && !tx_start && !rd_en) begin
            tx_data  <= upper(dout);    // FWFT：不用先讀，dout 已經是最前面的字元
            tx_start <= 1'b1;
            if (second) begin
                rd_en  <= 1'b1;         // 第二次送出時，才把這個字元從 FIFO 取走
                second <= 1'b0;
            end else begin
                second <= 1'b1;
            end
        end
    end

    uart_tx #(.CLKS_PER_BIT(TX_CPB)) u_tx (
        .clk(clk200), .data(tx_data), .start(tx_start),
        .tx(UART_RXD_OUT), .busy(tx_busy)
    );

    // ---------- 100 MHz：狀態顯示 ----------
    reg [7:0] rx_count = 8'd0;
    reg       overflow = 1'b0;
    always @(posedge clk100) begin
        if (rx_valid)         rx_count <= rx_count + 1'b1;
        if (rx_valid && full) overflow <= 1'b1;     // FIFO 滿了還有資料進來
    end

    assign LED = {locked, overflow, 6'd0, rx_count};
endmodule
