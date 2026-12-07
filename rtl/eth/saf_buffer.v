// Store-and-forward 暫存區：整個封包收完、CRC 正確才放行，錯誤就整包丟棄
// 每個 byte 連同到達時間一起存，重播時一起送出，延遲量測才能從「網路到達」算起
module saf_buffer #(
    parameter integer AW = 11                    // 2048 bytes，大於最大 UDP payload
)(
    input  wire        clk,

    input  wire [7:0]  in_data,
    input  wire        in_valid,
    input  wire        in_first,
    input  wire [31:0] in_ts,                    // 這個 byte 到達的時間
    input  wire        pkt_good,                 // 封包結束，CRC 正確 → 確認
    input  wire        pkt_bad,                  // 封包結束，CRC 錯誤 → 丟棄

    output reg  [7:0]  out_data  = 8'd0,
    output reg         out_valid = 1'b0,
    output reg         out_first = 1'b0,
    output reg  [31:0] out_ts    = 32'd0
);
    (* ram_style = "block" *) reg [40:0] mem [0:(1 << AW) - 1];   // {first, data, ts}

    reg [AW-1:0] wp = 0;        // 寫入位置
    reg [AW-1:0] cp = 0;        // 已確認資料的結尾（讀取端只能讀到這裡）
    reg [AW-1:0] rp = 0;        // 讀取位置

    // ---------- 寫入端 ----------
    always @(posedge clk) begin
        if (in_valid) mem[wp] <= {in_first, in_data, in_ts};
        if (pkt_bad)       wp <= cp;               // 丟棄：退回到這個封包的開頭
        else if (in_valid) wp <= wp + 1'b1;

        if (pkt_good)      cp <= wp;               // 確認：整個封包可以讀了
    end

    // ---------- 讀取端：每個時脈 1 個 byte ----------
    always @(posedge clk) begin
        out_valid <= 1'b0;
        if (rp != cp) begin
            {out_first, out_data, out_ts} <= mem[rp];
            out_valid <= 1'b1;
            rp        <= rp + 1'b1;
        end
    end
endmodule
