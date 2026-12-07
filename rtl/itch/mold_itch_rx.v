// MoldUDP64 + ITCH 5.0 解析：從 UDP payload 拆出每則 ITCH 訊息
// 支援 A / E / X / D，以及 S（System Event，事件代碼放在 m_side）
// Session 改變時，序號重新開始，不算缺號
module mold_itch_rx (
    input  wire        clk,
    input  wire [7:0]  pay_data,
    input  wire        pay_valid,
    input  wire        pay_first,

    output reg         m_valid  = 1'b0,
    output reg  [7:0]  m_type   = 8'd0,
    output reg  [63:0] m_ref    = 64'd0,
    output reg  [7:0]  m_side   = 8'd0,    // A：買賣方；S：事件代碼
    output reg  [31:0] m_shares = 32'd0,
    output reg  [31:0] m_price  = 32'd0,

    output reg  [15:0] msg_count = 16'd0,
    output reg  [15:0] len_err   = 16'd0,
    output reg  [15:0] gap_count = 16'd0,
    output reg  [63:0] next_seq  = 64'd1
);
    localparam [2:0] HDR = 3'd0, LEN_HI = 3'd1, LEN_LO = 3'd2, BODY = 3'd3, DONE = 3'd4;
    reg [2:0]  state     = DONE;
    reg [4:0]  hidx      = 5'd0;
    reg [79:0] sess      = 80'd0;        // 這個封包的 Session（10 bytes）
    reg [79:0] last_sess = 80'd0;        // 上一個 Session
    reg [63:0] seq       = 64'd0;
    reg [7:0]  cnt_hi    = 8'd0;
    reg [15:0] left      = 16'd0;
    reg [15:0] len       = 16'd0;
    reg [15:0] idx       = 16'd0;
    reg        fin       = 1'b0;

    reg [7:0]  t      = 8'd0;
    reg [63:0] ref_r  = 64'd0;
    reg [7:0]  side_r = 8'd0;
    reg [31:0] sh_r   = 32'd0;
    reg [31:0] px_r   = 32'd0;

    wire [15:0] count   = {cnt_hi, pay_data};
    wire [15:0] len_now = {len[15:8], pay_data};

    wire [15:0] exp_len = (t == "A") ? 16'd36 :
                          (t == "E") ? 16'd31 :
                          (t == "X") ? 16'd23 :
                          (t == "D") ? 16'd19 :
                          (t == "S") ? 16'd12 : 16'd0;

    always @(posedge clk) begin
        m_valid <= 1'b0;
        fin     <= 1'b0;

        if (pay_valid) begin
            if (pay_first) begin
                state <= HDR;
                hidx  <= 5'd1;
                sess  <= {72'd0, pay_data};
                seq   <= 64'd0;
            end else begin
                case (state)
                    // ---------- MoldUDP64 標頭 ----------
                    HDR: begin
                        if (hidx <= 5'd9)                   sess <= {sess[71:0], pay_data};
                        if (hidx >= 5'd10 && hidx <= 5'd17) seq  <= {seq[55:0], pay_data};
                        if (hidx == 5'd18) cnt_hi <= pay_data;
                        if (hidx == 5'd19) begin
                            if (sess != last_sess)
                                last_sess <= sess;
// 新 Session：序號重新開始
                            else if (seq != next_seq)
                                gap_count <= gap_count + 1'b1;
// 同一個 Session 卻跳號
                            next_seq <= seq + count;
                            left     <= count;
                            state    <= (count == 16'd0 || count == 16'hFFFF) ? DONE : LEN_HI;
                        end
                        hidx <= hidx + 1'b1;
                    end

                    LEN_HI: begin
                        len[15:8] <= pay_data;
                        state     <= LEN_LO;
                    end

                    LEN_LO: begin
                        len[7:0] <= pay_data;
                        idx      <= 16'd0;
                        state    <= (len_now == 16'd0) ? DONE : BODY;
                    end

                    // ---------- ITCH 訊息本體 ----------
                    BODY: begin
                        if (idx == 16'd0) t <= pay_data;
                        if (idx >= 16'd11 && idx <= 16'd18) ref_r <= {ref_r[55:0], pay_data};
                        if (t == "A") begin
                            if (idx == 16'd19)                  side_r <= pay_data;
                            if (idx >= 16'd20 && idx <= 16'd23) sh_r   <= {sh_r[23:0], pay_data};
                            if (idx >= 16'd32 && idx <= 16'd35) px_r   <= {px_r[23:0], pay_data};
                        end else if (t == "E" || t == "X") begin
                            if (idx >= 16'd19 && idx <= 16'd22) sh_r   <= {sh_r[23:0], pay_data};
                        end else if (t == "S") begin
                            if (idx == 16'd11)                  side_r <= pay_data;    // 事件代碼
                        end

                        if (idx == len - 1'b1) begin
                            fin   <= 1'b1;
                            left  <= left - 1'b1;
                            state <= (left == 16'd1) ? DONE : LEN_HI;
                        end
                        idx <= idx + 1'b1;
                    end

                    default: ;
                endcase
            end
        end

        if (fin) begin
            if (len == exp_len) begin
                m_valid   <= 1'b1;
                m_type    <= t;
                m_ref     <= ref_r;
                m_side    <= (t == "A" || t == "S") ? side_r : 8'd0;
                m_shares  <= (t == "A" || t == "E" || t == "X") ? sh_r : 32'd0;
                m_price   <= (t == "A") ? px_r : 32'd0;
                msg_count <= msg_count + 1'b1;
            end else begin
                len_err   <= len_err + 1'b1;
            end
        end
    end
endmodule
