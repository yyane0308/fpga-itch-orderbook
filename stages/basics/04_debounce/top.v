// 訊號必須連續穩定 STABLE_CYCLES 個時脈，才採信新值
module debounce #(
    parameter integer STABLE_CYCLES = 1_000_000    // 100 MHz 下 10 ms
)(
    input  wire clk,
    input  wire din,
    output reg  dout = 1'b0
);
    reg [$clog2(STABLE_CYCLES)-1:0] cnt = 0;

    always @(posedge clk) begin
        if (din == dout) begin
            cnt <= 0;                       // 跟目前輸出一樣，重新計時
        end else if (cnt == STABLE_CYCLES - 1) begin
            dout <= din;                    // 新值撐夠久了，採信
            cnt  <= 0;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end
endmodule

module top (
    input  wire        CLK100MHZ,
    input  wire        BTNC,    // 計數
    input  wire        BTNU,    // 歸零
    output wire [15:0] LED
);
    // 同步器：外部按鈕跟時脈無關，先用兩級正反器接進來
    reg [1:0] sync_c = 2'b00, sync_u = 2'b00;
    always @(posedge CLK100MHZ) begin
        sync_c <= {sync_c[0], BTNC};
        sync_u <= {sync_u[0], BTNU};
    end
    wire btn_raw = sync_c[1];
    wire clr     = sync_u[1];

    wire btn_db;
    debounce u_db (.clk(CLK100MHZ), .din(btn_raw), .dout(btn_db));

    // 偵測上升沿（從 0 變 1 的那一刻）並計數
    reg raw_d = 1'b0, db_d = 1'b0;
    reg [7:0] cnt_raw = 8'd0, cnt_db = 8'd0;

    always @(posedge CLK100MHZ) begin
        raw_d <= btn_raw;
        db_d  <= btn_db;
        if (clr) begin
            cnt_raw <= 8'd0;
            cnt_db  <= 8'd0;
        end else begin
            if (btn_raw & ~raw_d) cnt_raw <= cnt_raw + 1'b1;
            if (btn_db  & ~db_d)  cnt_db  <= cnt_db  + 1'b1;
        end
    end

    assign LED = {cnt_raw, cnt_db};
endmodule
