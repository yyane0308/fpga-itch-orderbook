// Mini-MDP3 解析器：位元組串流 → 成交訊息（AXI-Stream 風格 valid/ready 輸出）
module mdp_parser (
    input  wire        clk,
    input  wire [7:0]  in_data,
    input  wire        in_valid,

    output reg         m_valid  = 1'b0,
    input  wire        m_ready,
    output reg  [31:0] m_seq    = 32'd0,
    output reg  [63:0] m_px9    = 64'd0,     // PRICE9 尾數
    output reg  [31:0] m_size   = 32'd0,
    output reg  [31:0] m_secid  = 32'd0,
    output reg  [31:0] m_rptseq = 32'd0,
    output reg  [7:0]  m_side   = 8'd0,      // 1 = 買方主動，2 = 賣方主動

    output reg  [15:0] msg_count  = 16'd0,   // 有效訊息數
    output reg  [15:0] err_count  = 16'd0,   // 格式或檢查碼錯誤
    output reg  [15:0] gap_count  = 16'd0,   // 序號缺號次數
    output reg  [15:0] drop_count = 16'd0    // 下游來不及收而丟掉的訊息
);
    localparam [7:0]  SYNC    = 8'hA5;
    localparam integer N_BYTES = 52;         // Sync 之後的 bytes 數
    localparam [1:0]  HUNT = 2'd0, COLLECT = 2'd1, CHECK = 2'd2;

    reg [1:0]  state = HUNT;
    reg [5:0]  cnt   = 6'd0;
    reg [7:0]  chk   = 8'd0;
    reg [8*N_BYTES-1:0] buffer = 0;
    reg [31:0] last_seq  = 32'd0;
    reg        have_last = 1'b0;

    // 欄位位置：byte k（1 起算）在 buffer[(k-1)*8 +: 寬度]
    // 小端序 + 右移暫存器 → 直接切片就是正確數值
    wire [31:0] f_seq      = buffer[  0 +: 32];   // byte 1–4
    wire [15:0] f_msg_size = buffer[ 96 +: 16];   // byte 13–14
    wire [15:0] f_block    = buffer[112 +: 16];   // byte 15–16
    wire [15:0] f_template = buffer[128 +: 16];   // byte 17–18
    wire [63:0] f_px9      = buffer[240 +: 64];   // byte 31–38
    wire [31:0] f_size     = buffer[304 +: 32];   // byte 39–42
    wire [31:0] f_secid    = buffer[336 +: 32];   // byte 43–46
    wire [31:0] f_rptseq   = buffer[368 +: 32];   // byte 47–50
    wire [7:0]  f_side     = buffer[400 +:  8];   // byte 51

    // byte 1–52 全部 XOR 起來應該是 0，再加上幾個標頭欄位檢查
    wire format_ok = (chk == 8'd0) &&
                     (f_msg_size == 16'd39) &&
                     (f_block    == 16'd29) &&
                     (f_template == 16'd48);

    always @(posedge clk) begin
        if (m_valid && m_ready) m_valid <= 1'b0;      // 下游收走了

        case (state)
            HUNT: begin                               // 尋找起始位元組
                if (in_valid && in_data == SYNC) begin
                    cnt   <= 6'd0;
                    chk   <= 8'd0;
                    state <= COLLECT;
                end
            end

            COLLECT: begin                            // 收集 52 個 bytes
                if (in_valid) begin
                    buffer <= {in_data, buffer[8*N_BYTES-1:8]};
                    chk    <= chk ^ in_data;
                    if (cnt == N_BYTES - 1) state <= CHECK;
                    else                    cnt   <= cnt + 1'b1;
                end
            end

            CHECK: begin                              // 驗證並輸出
                state <= HUNT;
                if (!format_ok) begin
                    err_count <= err_count + 1'b1;
                end else begin
                    msg_count <= msg_count + 1'b1;
                    if (have_last && f_seq != last_seq + 1)
                        gap_count <= gap_count + 1'b1;
                    last_seq  <= f_seq;
                    have_last <= 1'b1;

                    if (!m_valid || m_ready) begin
                        m_valid  <= 1'b1;
                        m_seq    <= f_seq;
                        m_px9    <= f_px9;
                        m_size   <= f_size;
                        m_secid  <= f_secid;
                        m_rptseq <= f_rptseq;
                        m_side   <= f_side;
                    end else begin
                        drop_count <= drop_count + 1'b1;
                    end
                end
            end

            default: state <= HUNT;
        endcase
    end
endmodule
