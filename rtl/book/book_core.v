// Order book 核心：委託單表 + 買賣價位表（BRAM），3 級 pipeline
// 價位表每格帶 16 位元版本號：收到 System Event "O" 時版本 +1，1 個時脈清空整本 book
// 只處理 A / E / X / D，其他類型（例如 S）不會動到 book
module book_core #(
    parameter [31:0] BASE = 32'd950000
)(
    input  wire        clk,
    input  wire        in_valid,
    input  wire [7:0]  in_type,
    input  wire [63:0] in_ref,
    input  wire [7:0]  in_side,
    input  wire [31:0] in_shares,
    input  wire [31:0] in_price,
    output reg         up_valid = 1'b0,
    output reg         up_side  = 1'b0,
    output reg  [9:0]  up_lvl   = 10'd0,
    output reg  [31:0] up_qty   = 32'd0,
    output reg         up_clear = 1'b0     // book 被清空（與 up_valid 同樣的時序）
);
    // ---------- 三張表（BRAM） ----------
    (* ram_style = "block" *) reg [42:0] ord_mem [0:1023];   // {side, lvl, shares}
    (* ram_style = "block" *) reg [47:0] bid_mem [0:1023];   // {epoch, qty}
    (* ram_style = "block" *) reg [47:0] ask_mem [0:1023];

    integer i;
    initial
        for (i = 0; i < 1024; i = i + 1) begin
            ord_mem[i] = 0;
            bid_mem[i] = 0;
            ask_mem[i] = 0;
        end

    reg [15:0] epoch = 16'd1;              // 目前版本；初始的 0 代表「從沒寫過」

    wire is_book  = (in_type == "A") || (in_type == "E") || (in_type == "X") || (in_type == "D");
    wire is_clear = (in_type == "S") && (in_side == "O");    // Start of Messages

    // ---------- 價格 → 價位編號 ----------
    wire [31:0] dpx    = in_price - BASE;
    wire [26:0] prod   = dpx[16:0] * 10'd656;
    wire [9:0]  lvl_in = prod[25:16];

    // ==================== 第 1 級 ====================
    reg         v1 = 1'b0, c1 = 1'b0;
    reg  [7:0]  t1 = 8'd0;
    reg  [9:0]  slot1 = 10'd0;
    reg         side1 = 1'b0;
    reg  [9:0]  lvl1  = 10'd0;
    reg  [31:0] sh1   = 32'd0;

    always @(posedge clk) begin
        v1 <= in_valid && is_book;
        c1 <= in_valid && is_clear;
        if (in_valid && is_clear) epoch <= epoch + 1'b1;     // 1 個時脈清空整本 book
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

    always @(posedge clk) begin
        ord_rd <= ord_mem[in_ref[9:0]];
        if (ord_we) ord_mem[ord_wa] <= ord_wd;
    end

    // ==================== 第 2 級 ====================
    wire        is_add = (t1 == "A");
    wire        o_side = ord_rd[42];
    wire [9:0]  o_lvl  = ord_rd[41:32];
    wire [31:0] o_sh   = ord_rd[31:0];

    wire [31:0] amt    = is_add ? sh1 : (t1 == "D") ? o_sh : sh1;
    wire        e_side = is_add ? side1 : o_side;
    wire [9:0]  e_lvl  = is_add ? lvl1  : o_lvl;

    reg         v2 = 1'b0, c2 = 1'b0;
    reg         add2  = 1'b0;
    reg         side2 = 1'b0;
    reg  [9:0]  lvl2  = 10'd0;
    reg  [31:0] amt2  = 32'd0;

    always @(posedge clk) begin
        v2     <= v1;
        c2     <= c1;
        ord_we <= 1'b0;
        if (v1) begin
            add2   <= is_add;
            side2  <= e_side;
            lvl2   <= e_lvl;
            amt2   <= amt;
            ord_we <= 1'b1;
            ord_wa <= slot1;
            ord_wd <= is_add ? {side1, lvl1, sh1} : {o_side, o_lvl, o_sh - amt};
        end
    end

    reg  [47:0] bid_rd = 48'd0, ask_rd = 48'd0;
    reg         lv_we   = 1'b0;
    reg         lv_side = 1'b0;
    reg  [9:0]  lv_wa   = 10'd0;
    reg  [47:0] lv_wd   = 48'd0;

    always @(posedge clk) begin
        bid_rd <= bid_mem[e_lvl];
        if (lv_we && !lv_side) bid_mem[lv_wa] <= lv_wd;
    end

    always @(posedge clk) begin
        ask_rd <= ask_mem[e_lvl];
        if (lv_we && lv_side) ask_mem[lv_wa] <= lv_wd;
    end

    // ==================== 第 3 級 ====================
    wire [47:0] rd    = side2 ? ask_rd : bid_rd;
    wire [31:0] old_q = (rd[47:32] == epoch) ? rd[31:0] : 32'd0;   // 版本不同 = 過期 = 0
    wire [31:0] new_q = add2 ? old_q + amt2 : old_q - amt2;

    always @(posedge clk) begin
        lv_we    <= 1'b0;
        up_valid <= 1'b0;
        up_clear <= c2;
        if (v2) begin
            lv_we    <= 1'b1;
            lv_side  <= side2;
            lv_wa    <= lvl2;
            lv_wd    <= {epoch, new_q};
            up_valid <= 1'b1;
            up_side  <= side2;
            up_lvl   <= lvl2;
            up_qty   <= new_q;
        end
    end
endmodule
