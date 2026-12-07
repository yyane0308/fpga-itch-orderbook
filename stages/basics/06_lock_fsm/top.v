// 按鈕前處理：同步 → debounce → 上升沿，每按一下輸出一個時脈寬的脈衝
module btn_pulse #(
    parameter integer STABLE_CYCLES = 1_000_000    // 100 MHz 下 10 ms
)(
    input  wire clk,
    input  wire btn,
    output wire pulse
);
    reg [1:0] sync = 2'b00;
    always @(posedge clk) sync <= {sync[0], btn};

    reg [$clog2(STABLE_CYCLES)-1:0] cnt = 0;
    reg db = 1'b0, db_d = 1'b0;
    always @(posedge clk) begin
        db_d <= db;
        if (sync[1] == db)                 cnt <= 0;
        else if (cnt == STABLE_CYCLES - 1) begin db <= sync[1]; cnt <= 0; end
        else                               cnt <= cnt + 1'b1;
    end

    assign pulse = db & ~db_d;
endmodule

// 密碼鎖狀態機：正確順序 上 → 左 → 右 → 下
module lock_fsm (
    input  wire       clk,
    input  wire       p_u, p_l, p_r, p_d,   // 方向鍵脈衝
    input  wire       p_c,                  // 中間鍵：重新上鎖
    output wire       unlocked,
    output wire       failed,
    output reg  [3:0] progress
);
    localparam [2:0] S0   = 3'd0,   // 尚未輸入
                     S1   = 3'd1,   // 已輸對 1 碼
                     S2   = 3'd2,   // 已輸對 2 碼
                     S3   = 3'd3,   // 已輸對 3 碼
                     OPEN = 3'd4,   // 開鎖
                     FAIL = 3'd5;   // 輸入錯誤

    reg [2:0] state = S0;
    reg [2:0] next;
    wire any = p_u | p_l | p_r | p_d;

    // 下一個狀態（組合邏輯）
    always @(*) begin
        next = state;                    // 預設：維持原狀態
        if (p_c) begin
            next = S0;
        end else if (any) begin
            case (state)
                S0: next = p_u ? S1   : FAIL;
                S1: next = p_l ? S2   : FAIL;
                S2: next = p_r ? S3   : FAIL;
                S3: next = p_d ? OPEN : FAIL;
                default: next = state;   // OPEN、FAIL 只能用中間鍵離開
            endcase
        end
    end

    // 狀態暫存器（時脈邏輯）
    always @(posedge clk) state <= next;

    // 輸出只由目前狀態決定
    assign unlocked = (state == OPEN);
    assign failed   = (state == FAIL);

    always @(*) begin
        case (state)
            S1:      progress = 4'b0001;
            S2:      progress = 4'b0011;
            S3:      progress = 4'b0111;
            OPEN:    progress = 4'b1111;
            default: progress = 4'b0000;
        endcase
    end
endmodule

module top (
    input  wire        CLK100MHZ,
    input  wire        BTNU, BTNL, BTNR, BTND, BTNC,
    output wire [15:0] LED,
    output wire        LED16_R, LED16_G, LED16_B
);
    wire p_u, p_l, p_r, p_d, p_c;
    btn_pulse bu (.clk(CLK100MHZ), .btn(BTNU), .pulse(p_u));
    btn_pulse bl (.clk(CLK100MHZ), .btn(BTNL), .pulse(p_l));
    btn_pulse br (.clk(CLK100MHZ), .btn(BTNR), .pulse(p_r));
    btn_pulse bd (.clk(CLK100MHZ), .btn(BTND), .pulse(p_d));
    btn_pulse bc (.clk(CLK100MHZ), .btn(BTNC), .pulse(p_c));

    wire       unlocked, failed;
    wire [3:0] progress;
    lock_fsm u_fsm (.clk(CLK100MHZ),
                    .p_u(p_u), .p_l(p_l), .p_r(p_r), .p_d(p_d), .p_c(p_c),
                    .unlocked(unlocked), .failed(failed), .progress(progress));

    assign LED     = {12'd0, progress};
    assign LED16_G = unlocked;
    assign LED16_R = failed;
    assign LED16_B = 1'b0;
endmodule
