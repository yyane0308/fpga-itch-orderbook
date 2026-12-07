// 兩位數 BCD 加法器：逐位相加，超過 9 就減 10 並進位
module bcd_add2 (
    input  wire [3:0] a1, a0, b1, b0,   // 十位、個位
    output reg  [3:0] s2, s1, s0,       // 百位、十位、個位
    output wire       err               // 任一輸入位數 > 9
);
    assign err = (a1 > 9) | (a0 > 9) | (b1 > 9) | (b0 > 9);

    reg [4:0] t0, t1;
    reg       c0;
    always @(*) begin
        t0 = a0 + b0;                       // 個位
        if (t0 > 9) begin s0 = t0 - 5'd10; c0 = 1'b1; end
        else        begin s0 = t0[3:0];    c0 = 1'b0; end

        t1 = a1 + b1 + c0;                  // 十位 + 進位
        if (t1 > 9) begin s1 = t1 - 5'd10; s2 = 4'd1; end
        else        begin s1 = t1[3:0];    s2 = 4'd0; end
    end
endmodule

module top (
    input  wire        CLK100MHZ,
    input  wire [15:0] SW,
    output reg  [6:0]  SEG,   // {g,f,e,d,c,b,a}，低電位亮
    output wire        DP,
    output reg  [7:0]  AN     // 低電位選中該位數，AN[0] 在最右邊
);
    wire [3:0] a1 = SW[15:12], a0 = SW[11:8];
    wire [3:0] b1 = SW[7:4],   b0 = SW[3:0];

    wire [3:0] s2, s1, s0;
    wire       err;
    bcd_add2 u_add (.a1(a1), .a0(a0), .b1(b1), .b0(b0),
                    .s2(s2), .s1(s1), .s0(s0), .err(err));

    localparam [3:0] D_E = 4'd10, D_BLANK = 4'd15;

    function [3:0] chk(input [3:0] d);      // 輸入超過 9 顯示 E
        chk = (d > 4'd9) ? D_E : d;
    endfunction

    // 掃描：每次只點亮一位數，輪流切換
    reg [19:0] refresh = 20'd0;
    always @(posedge CLK100MHZ) refresh <= refresh + 1'b1;
    wire [2:0] idx = refresh[19:17];       // 約每 1.3 ms 換下一位

    reg [3:0] digit;
    always @(*) begin
        AN      = 8'hFF;
        AN[idx] = 1'b0;
        case (idx)
            3'd7: digit = chk(a1);
            3'd6: digit = chk(a0);
            3'd5: digit = chk(b1);
            3'd4: digit = chk(b0);
            3'd3: digit = D_BLANK;
            3'd2: digit = err ? D_E : (s2 == 0 ? D_BLANK : s2);
// 前導零不顯示
            3'd1: digit = err ? D_E : (s2 == 0 && s1 == 0 ? D_BLANK : s1);
            default: digit = err ? D_E : s0;
        endcase
    end

    // 數字 → 七段（低電位亮）
    always @(*) begin
        case (digit)
            4'd0:  SEG = 7'b1000000;
            4'd1:  SEG = 7'b1111001;
            4'd2:  SEG = 7'b0100100;
            4'd3:  SEG = 7'b0110000;
            4'd4:  SEG = 7'b0011001;
            4'd5:  SEG = 7'b0010010;
            4'd6:  SEG = 7'b0000010;
            4'd7:  SEG = 7'b1111000;
            4'd8:  SEG = 7'b0000000;
            4'd9:  SEG = 7'b0010000;
            D_E:   SEG = 7'b0000110;
            default: SEG = 7'b1111111;     // 空白
        endcase
    end

    assign DP = 1'b1;   // 小數點不亮
endmodule
