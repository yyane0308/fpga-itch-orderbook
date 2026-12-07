// ITCH 5.0 解析器（A / E / X / D 四種訊息），邊收邊擷取欄位
// UART 封裝：[0xA5][長度 2 bytes][ITCH 訊息][XOR 檢查碼]
// 可以每個時脈收一個 byte
module itch_parser (
    input  wire        clk,
    input  wire [7:0]  in_data,
    input  wire        in_valid,

    output reg         m_valid  = 1'b0,
    output reg  [7:0]  m_type   = 8'd0,    // "A" / "E" / "X" / "D"
    output reg  [63:0] m_ref    = 64'd0,   // Order Reference Number
    output reg  [7:0]  m_side   = 8'd0,    // "B" / "S"（只有 A 有，其他為 0）
    output reg  [31:0] m_shares = 32'd0,   // A：股數；E：成交股數；X：取消股數；D：0
    output reg  [31:0] m_price  = 32'd0,   // Price(4)（只有 A 有，其他為 0）

    output reg  [15:0] msg_count = 16'd0,
    output reg  [15:0] err_count = 16'd0
);
    localparam [7:0] SYNC = 8'hA5;
    localparam [2:0] HUNT = 3'd0, LEN_HI = 3'd1, LEN_LO = 3'd2, BODY = 3'd3, CHK = 3'd4;

    reg [2:0]  state = HUNT;
    reg [15:0] len   = 16'd0;
    reg [15:0] idx   = 16'd0;
    reg [7:0]  chk   = 8'd0;

    reg [7:0]  t      = 8'd0;
    reg [63:0] ref_r  = 64'd0;
    reg [7:0]  side_r = 8'd0;
    reg [31:0] sh_r   = 32'd0;
    reg [31:0] px_r   = 32'd0;

    // 每種訊息應有的長度
    wire [15:0] exp_len = (t == "A") ? 16'd36 :
                          (t == "E") ? 16'd31 :
                          (t == "X") ? 16'd23 :
                          (t == "D") ? 16'd19 : 16'd0;

    wire [15:0] len_now = {len[15:8], in_data};

    always @(posedge clk) begin
        m_valid <= 1'b0;

        case (state)
            HUNT: begin
                if (in_valid && in_data == SYNC) begin
                    chk   <= 8'd0;
                    state <= LEN_HI;
                end
            end

            LEN_HI: begin
                if (in_valid) begin
                    len[15:8] <= in_data;
                    chk       <= in_data;
                    state     <= LEN_LO;
                end
            end

            LEN_LO: begin
                if (in_valid) begin
                    len[7:0] <= in_data;
                    chk      <= chk ^ in_data;
                    idx      <= 16'd0;
                    // 長度不合理（0 或太長）就當作雜訊，重新找起始位元組
                    state    <= (len_now == 16'd0 || len_now > 16'd64) ? HUNT : BODY;
                end
            end

            BODY: begin
                if (in_valid) begin
                    chk <= chk ^ in_data;

                    // 第 0 個 byte 是訊息類型
                    if (idx == 16'd0) t <= in_data;

                    // 所有類型：Order Reference Number 在第 11～18 byte
                    if (idx >= 16'd11 && idx <= 16'd18) ref_r <= {ref_r[55:0], in_data};

                    // 其他欄位位置依類型而不同
                    if (t == "A") begin
                        if (idx == 16'd19)                      side_r <= in_data;
                        if (idx >= 16'd20 && idx <= 16'd23)     sh_r   <= {sh_r[23:0], in_data};
                        if (idx >= 16'd32 && idx <= 16'd35)     px_r   <= {px_r[23:0], in_data};
                    end else if (t == "E" || t == "X") begin
                        if (idx >= 16'd19 && idx <= 16'd22)     sh_r   <= {sh_r[23:0], in_data};
                    end

                    if (idx == len - 1'b1) state <= CHK;
                    idx <= idx + 1'b1;
                end
            end

            CHK: begin
                if (in_valid) begin
                    state <= HUNT;
                    if (chk == in_data && len == exp_len) begin
                        m_valid   <= 1'b1;
                        m_type    <= t;
                        m_ref     <= ref_r;
                        m_side    <= (t == "A") ? side_r : 8'd0;
                        m_shares  <= (t == "D") ? 32'd0  : sh_r;
                        m_price   <= (t == "A") ? px_r   : 32'd0;
                        msg_count <= msg_count + 1'b1;
                    end else begin
                        err_count <= err_count + 1'b1;
                    end
                end
            end

            default: state <= HUNT;
        endcase
    end
endmodule