// 把每一次 BBO 編成 14 bytes（大端序），全部串起來算 CRC32
// clear：book 被重置時，雜湊也重新開始
module bbo_hash (
    input  wire        clk,
    input  wire        clear,
    input  wire        bbo_valid,
    input  wire        has_bid,
    input  wire [9:0]  bid_lvl,
    input  wire [31:0] bid_qty,
    input  wire        has_ask,
    input  wire [9:0]  ask_lvl,
    input  wire [31:0] ask_qty,
    output reg  [31:0] crc = 32'hFFFFFFFF
);
    function [31:0] crc_byte(input [31:0] c, input [7:0] d);
        integer k;
        reg [31:0] x;
        begin
            x = c;
            for (k = 0; k < 8; k = k + 1)
                x = (x[0] ^ d[k]) ? ((x >> 1) ^ 32'hEDB88320) : (x >> 1);
            crc_byte = x;
        end
    endfunction

    reg [111:0] sh = 112'd0;
    reg [3:0]   n  = 4'd0;

    always @(posedge clk) begin
        if (clear) begin
            crc <= 32'hFFFFFFFF;
            n   <= 4'd0;
        end else if (bbo_valid) begin
            sh <= {7'd0, has_bid, 6'd0, bid_lvl, bid_qty,
                   7'd0, has_ask, 6'd0, ask_lvl, ask_qty};
            n  <= 4'd14;
        end else if (n != 4'd0) begin
            crc <= crc_byte(crc, sh[111:104]);
            sh  <= sh << 8;
            n   <= n - 1'b1;
        end
    end
endmodule
