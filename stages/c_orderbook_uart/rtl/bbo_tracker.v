// 最佳買賣價追蹤：點陣圖 + 階層式優先編碼器，固定 4 個時脈
// 輸入：book_core 的價位更新
// 輸出：每次更新後的最佳買價、賣價（價位編號）與該價位總量
module bbo_tracker (
    input  wire        clk,
    input  wire        up_valid,
    input  wire        up_side,              // 0 = 買方，1 = 賣方
    input  wire [9:0]  up_lvl,
    input  wire [31:0] up_qty,

    output reg         bbo_valid = 1'b0,
    output reg         has_bid   = 1'b0,
    output reg  [9:0]  bid_lvl   = 10'd0,
    output reg  [31:0] bid_qty   = 32'd0,
    output reg         has_ask   = 1'b0,
    output reg  [9:0]  ask_lvl   = 10'd0,
    output reg  [31:0] ask_qty   = 32'd0
);
    // ---------- 32 位元優先編碼器：回傳 {找到了, 位置} ----------
    function [5:0] hi32;                     // 最高的 1（找最佳買價）
        input [31:0] x;
        integer j;
        begin
            hi32 = 6'd0;
            for (j = 0; j < 32; j = j + 1)
                if (x[j]) hi32 = {1'b1, j[4:0]};
        end
    endfunction

    function [5:0] lo32;                     // 最低的 1（找最佳賣價）
        input [31:0] x;
        integer j;
        begin
            lo32 = 6'd0;
            for (j = 31; j >= 0; j = j - 1)
                if (x[j]) lo32 = {1'b1, j[4:0]};
        end
    endfunction

    // ---------- 點陣圖：每個價位有沒有量 ----------
    reg [1023:0] bid_bm = 1024'd0;
    reg [1023:0] ask_bm = 1024'd0;

    // ---------- 複製一份價位表，專門給 BBO 讀量 ----------
    (* ram_style = "block" *) reg [31:0] bid_q [0:1023];
    (* ram_style = "block" *) reg [31:0] ask_q [0:1023];
    integer i;
    initial
        for (i = 0; i < 1024; i = i + 1) begin
            bid_q[i] = 32'd0;
            ask_q[i] = 32'd0;
        end

    // ==================== 第 0 級：更新點陣圖 ====================
    reg v1 = 1'b0;
    always @(posedge clk) begin
        v1 <= up_valid;
        if (up_valid) begin
            if (up_side) ask_bm[up_lvl] <= (up_qty != 32'd0);
            else         bid_bm[up_lvl] <= (up_qty != 32'd0);
        end
    end

    // ==================== 第 1 級：哪幾組有量？找最佳的那組 ====================
    wire [31:0] bid_grp, ask_grp;
    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : grp
            assign bid_grp[g] = |bid_bm[32*g +: 32];
            assign ask_grp[g] = |ask_bm[32*g +: 32];
        end
    endgenerate

    reg       v2 = 1'b0;
    reg [5:0] bgrp = 6'd0, agrp = 6'd0;      // {找到了, 組號}
    always @(posedge clk) begin
        v2 <= v1;
        if (v1) begin
            bgrp <= hi32(bid_grp);
            agrp <= lo32(ask_grp);
        end
    end

    // ==================== 第 2 級：組內找最佳位元，讀出該價位的量 ====================
    wire [31:0] bword = bid_bm[32*bgrp[4:0] +: 32];
    wire [31:0] aword = ask_bm[32*agrp[4:0] +: 32];
    wire [5:0]  bbit  = hi32(bword);
    wire [5:0]  abit  = lo32(aword);
    wire [9:0]  bsel  = {bgrp[4:0], bbit[4:0]};
    wire [9:0]  asel  = {agrp[4:0], abit[4:0]};

    reg [31:0] bid_q_rd = 32'd0, ask_q_rd = 32'd0;

    always @(posedge clk) begin               // 買方價位表（複製）
        if (up_valid && !up_side) bid_q[up_lvl] <= up_qty;
        bid_q_rd <= bid_q[bsel];
    end

    always @(posedge clk) begin               // 賣方價位表（複製）
        if (up_valid && up_side) ask_q[up_lvl] <= up_qty;
        ask_q_rd <= ask_q[asel];
    end

    reg       v3 = 1'b0;
    reg       bfound3 = 1'b0, afound3 = 1'b0;
    reg [9:0] bsel3 = 10'd0, asel3 = 10'd0;
    always @(posedge clk) begin
        v3 <= v2;
        if (v2) begin
            bfound3 <= bgrp[5];
            afound3 <= agrp[5];
            bsel3   <= bsel;
            asel3   <= asel;
        end
    end

    // ==================== 第 3 級：輸出 ====================
    always @(posedge clk) begin
        bbo_valid <= v3;
        if (v3) begin
            has_bid <= bfound3;
            bid_lvl <= bfound3 ? bsel3    : 10'd0;
            bid_qty <= bfound3 ? bid_q_rd : 32'd0;
            has_ask <= afound3;
            ask_lvl <= afound3 ? asel3    : 10'd0;
            ask_qty <= afound3 ? ask_q_rd : 32'd0;
        end
    end
endmodule