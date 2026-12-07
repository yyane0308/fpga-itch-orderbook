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
module top (
    input  wire        CLK100MHZ,
    input  wire        UART_TXD_IN,       // 電腦 → FPGA：行情
    output wire        UART_RXD_OUT,      // FPGA → 電腦：下單
    output wire [15:0] LED,
    output wire        LED16_R, LED16_G, LED16_B
);
    wire clk = CLK100MHZ;

    // ---------- 行情接收 ----------
    wire [7:0] rx_data;
    wire       rx_valid;
    uart_rx u_rx (.clk(clk), .rx(UART_TXD_IN), .data(rx_data), .valid(rx_valid));

    wire        m_valid;
    wire [31:0] m_seq, m_size, m_secid, m_rptseq;
    wire [63:0] m_px9;
    wire [7:0]  m_side;
    wire [15:0] msg_count, err_count, gap_count, drop_count;

    mdp_parser u_parser (
        .clk(clk), .in_data(rx_data), .in_valid(rx_valid),
        .m_valid(m_valid), .m_ready(1'b1),
        .m_seq(m_seq), .m_px9(m_px9), .m_size(m_size),
        .m_secid(m_secid), .m_rptseq(m_rptseq), .m_side(m_side),
        .msg_count(msg_count), .err_count(err_count),
        .gap_count(gap_count), .drop_count(drop_count)
    );

    // ---------- 延遲量測：記錄最後一個 byte 收到的 cycle ----------
    reg [31:0] cyc  = 32'd0;
    reg [31:0] t_in = 32'd0;
    always @(posedge clk) begin
        cyc <= cyc + 1'b1;
        if (rx_valid) t_in <= cyc;
    end

    // ---------- 策略 ----------
    wire        sig_valid;
    wire [7:0]  sig_side;
    wire [31:0] sig_seq;
    wire [47:0] sig_px;

    strategy u_strat (
        .clk(clk), .in_valid(m_valid),
        .in_px(m_px9[47:0]), .in_size(m_size[15:0]), .in_seq(m_seq),
        .sig_valid(sig_valid), .sig_side(sig_side), .sig_seq(sig_seq), .sig_px(sig_px)
    );

    wire [31:0] latency = cyc - t_in;      // tick 收完 → 訊號產生

    // ---------- 下單 ----------
    wire       ord_ready;
    wire [7:0] tx_data;
    wire       tx_start, tx_busy;

    order_tx u_ord (
        .clk(clk),
        .s_valid(sig_valid), .s_ready(ord_ready),
        .side(sig_side), .seq(sig_seq), .px9({16'd0, sig_px}), .latency(latency[15:0]),
        .tx_data(tx_data), .tx_start(tx_start), .tx_busy(tx_busy)
    );
    uart_tx u_tx (.clk(clk), .data(tx_data), .start(tx_start),
                  .tx(UART_RXD_OUT), .busy(tx_busy));

    // ---------- 狀態燈 ----------
    reg [7:0] buy_count  = 8'd0;
    reg [7:0] sell_count = 8'd0;
    reg [7:0] last_side  = 8'd0;
    always @(posedge clk)
        if (sig_valid) begin
            last_side <= sig_side;
            if (sig_side == 8'd1) buy_count  <= buy_count  + 1'b1;
            else                  sell_count <= sell_count + 1'b1;
        end

    // LED15–8：買單數，LED7–0：賣單數
    assign LED = {buy_count, sell_count};

    // 最後一筆下單：買紅、賣綠（台灣慣例），只亮 1/8 時間降低亮度
    wire dim = cyc[0] & cyc[1] & cyc[2];
    assign LED16_R = (last_side == 8'd1) & dim;
    assign LED16_G = (last_side == 8'd2) & dim;
    assign LED16_B = 1'b0;
endmodule
