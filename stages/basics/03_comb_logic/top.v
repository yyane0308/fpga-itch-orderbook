// 4 位元加法器
module adder4 (
    input  wire [3:0] a,
    input  wire [3:0] b,
    output wire [4:0] sum
);
    assign sum = a + b;     // 結果要 5 位元：15 + 15 = 30
endmodule

// 3 對 8 解碼器：輸入 n，輸出第 n 個位元為 1
module decoder3to8 (
    input  wire [2:0] in,
    output wire [7:0] out
);
    assign out = 8'b0000_0001 << in;
endmodule

// 頂層：用 SW[15:14] 選擇要顯示哪個結果
module top (
    input  wire [15:0] SW,
    output reg  [15:0] LED
);
    wire [3:0] a   = SW[3:0];
    wire [3:0] b   = SW[7:4];
    wire [1:0] sel = SW[15:14];

    wire [4:0] sum;
    wire [7:0] dec;

    // 使用（實例化）上面兩個模組
    adder4      u_add (.a(a), .b(b), .sum(sum));
    decoder3to8 u_dec (.in(SW[2:0]), .out(dec));

    // 4 選 1 多工器
    always @(*) begin
        case (sel)
            2'b00:   LED = {11'd0, sum};
            2'b01:   LED = {8'd0, dec};
            2'b10:   LED = {12'd0, a & b};
            default: LED = {12'd0, a ^ b};
        endcase
    end
endmodule
