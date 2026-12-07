// Order book 核心：委託單表 + 買賣價位表（BRAM），3 級 pipeline
// 輸入：itch_parser 解析後的訊息
// 輸出：每則訊息更新後，「哪一邊、哪個價位、新總量」
// 假設：訊息之間至少間隔 3 個時脈（最短封包 23 bytes，遠遠足夠）
module book_core #(
    parameter [31:0] BASE = 32'd950000          // 價位 0 的價格（$95.0000）
)(
    input  wire        clk,
    input  wire        in_valid,
    input  wire [7:0]  in_type,
    input  wire [63:0] in_ref,
    input  wire [7:0]  in_side,
    input  wire [31:0] in_shares,
    input  wire [31:0] in_price,

    output reg         up_valid = 1'b0,
    output reg         up_side  = 1'b0,          // 0 = 買方，1 = 賣方
    output reg  [9:0]  up_lvl   = 10'd0,
    output reg  [31:0] up_qty   = 32'd0          // 該價位更新後的總量
);
    // ---------- 三張表（BRAM），初始全 0 ----------
    (* ram_style = "block" *) reg [42:0] ord_mem [0:1023];   // {side, lvl[9:0], shares[31:0]}
    (* ram_style = "block" *) reg [31:0] bid_mem [0:1023];
    (* ram_style = "block" *) reg [31:0] ask_mem [0:1023];

    integer i;
    initial
        for (i = 0; i < 1024; i = i + 1) begin
            ord_mem[i] = 0;
            bid_mem[i] = 0;
            ask_mem[i] = 0;
        end

    // ---------- 價格 → 價位編號：(price - BASE) / 100 = × 656 >> 16 ----------
    wire [31:0] dpx    = in_price - BASE;
    wire [26:0] prod   = dpx[16:0] * 10'd656;
    wire [9:0]  lvl_in = prod[25:16];

    // ==================== 第 1 級：讀委託單表 ====================
    reg         v1 = 1'b0;
    reg  [7:0]  t1 = 8'd0;
    reg  [9:0]  slot1 = 10'd0;
    reg         side1 = 1'b0;
    reg  [9:0]  lvl1  = 10'd0;
    reg  [31:0] sh1   = 32'd0;

    always @(posedge clk) begin
        v1 <= in_valid;
        if (in_valid) begin
            t1    <= in_type;
            slot1 <= in_ref[9:0];
            side1 <= (in_side == "S");
            lvl1  <= lvl_in;
            sh1   <= in_shares;
        end
    end

    reg  [42:0] ord_rd = 0;
    reg         ord_we = 1'b0;
    reg  [9:0]  ord_wa = 10'd0;
    reg  [42:0] ord_wd = 0;

    always @(posedge clk) begin                   // 委託單表：同步讀、同步寫
        ord_rd <= ord_mem[in_ref[9:0]];
        if (ord_we) ord_mem[ord_wa] <= ord_wd;
    end

    // ==================== 第 2 級：決定影響哪個價位，讀價位表 ====================
    wire        is_add = (t1 == "A");
    wire        o_side = ord_rd[42];
    wire [9:0]  o_lvl  = ord_rd[41:32];
    wire [31:0] o_sh   = ord_rd[31:0];

    wire [31:0] amt    = is_add ? sh1 : (t1 == "D") ? o_sh : sh1;   // 加或減多少
    wire        e_side = is_add ? side1 : o_side;
    wire [9:0]  e_lvl  = is_add ? lvl1  : o_lvl;

    reg         v2 = 1'b0;
    reg         add2  = 1'b0;
    reg         side2 = 1'b0;
    reg  [9:0]  lvl2  = 10'd0;
    reg  [31:0] amt2  = 32'd0;

    always @(posedge clk) begin
        v2     <= v1;
        ord_we <= 1'b0;
        if (v1) begin
            add2   <= is_add;
            side2  <= e_side;
            lvl2   <= e_lvl;
            amt2   <= amt;
            ord_we <= 1'b1;                       // 更新委託單表
            ord_wa <= slot1;
            ord_wd <= is_add ? {side1, lvl1, sh1} : {o_side, o_lvl, o_sh - amt};
        end
    end

    reg  [31:0] bid_rd = 32'd0, ask_rd = 32'd0;
    reg         lv_we   = 1'b0;
    reg         lv_side = 1'b0;
    reg  [9:0]  lv_wa   = 10'd0;
    reg  [31:0] lv_wd   = 32'd0;

    always @(posedge clk) begin                   // 買方價位表
        bid_rd <= bid_mem[e_lvl];
        if (lv_we && !lv_side) bid_mem[lv_wa] <= lv_wd;
    end

    always @(posedge clk) begin                   // 賣方價位表
        ask_rd <= ask_mem[e_lvl];
        if (lv_we && lv_side) ask_mem[lv_wa] <= lv_wd;
    end

    // ==================== 第 3 級：加減後寫回，輸出更新 ====================
    wire [31:0] old_q = side2 ? ask_rd : bid_rd;
    wire [31:0] new_q = add2 ? old_q + amt2 : old_q - amt2;

    always @(posedge clk) begin
        lv_we    <= 1'b0;
        up_valid <= 1'b0;
        if (v2) begin
            lv_we    <= 1'b1;
            lv_side  <= side2;
            lv_wa    <= lvl2;
            lv_wd    <= new_q;
            up_valid <= 1'b1;
            up_side  <= side2;
            up_lvl   <= lvl2;
            up_qty   <= new_q;
        end
    end
endmodule