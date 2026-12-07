`timescale 1ns / 1ps

module tb_report;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg         s_valid = 1'b0;
    wire        s_ready;
    reg  [31:0] seq = 0, size = 0, secid = 0, rptseq = 0;
    reg  [63:0] px9 = 0;
    reg  [7:0]  side = 0;
    wire [7:0]  tx_data;
    wire        tx_start, tx_busy, line;

    report_tx dut (
        .clk(clk), .s_valid(s_valid), .s_ready(s_ready),
        .seq(seq), .px9(px9), .size(size), .secid(secid),
        .rptseq(rptseq), .side(side),
        .tx_data(tx_data), .tx_start(tx_start), .tx_busy(tx_busy)
    );
    uart_tx #(.CLKS_PER_BIT(16)) u_tx (.clk(clk), .data(tx_data), .start(tx_start),
                                      .tx(line), .busy(tx_busy));

    // 記錄每個交給 uart_tx 的 byte
    reg [7:0] got [0:127];
    integer   n_got = 0;
    always @(posedge clk)
        if (tx_start) begin
            got[n_got] = tx_data;
            n_got = n_got + 1;
        end

    // 預期值
    reg [31:0] e_seq  [0:2];
    reg [63:0] e_px9  [0:2];
    reg [31:0] e_size [0:2];
    reg [7:0]  e_side [0:2];

    // 等到 s_ready 才送（背壓）
    task send_msg(input integer m);
        begin
            @(negedge clk);
            while (!s_ready) @(negedge clk);
            seq = e_seq[m];  px9 = e_px9[m];  size = e_size[m];
            secid = 1001;    rptseq = e_seq[m];  side = e_side[m];
            s_valid = 1'b1;
            @(negedge clk);
            s_valid = 1'b0;
        end
    endtask

    integer m, base, k;
    integer errors = 0;
    reg [7:0]  x;
    reg [31:0] g_seq, g_size;
    reg [63:0] g_px9;
    initial begin
        e_seq[0] = 1;   e_px9[0] = 64'd23000000000000;  e_size[0] = 1; e_side[0] = 1;
        e_seq[1] = 2;   e_px9[1] = 64'd23001000000000;  e_size[1] = 20; e_side[1] = 2;
        e_seq[2] = 300; e_px9[2] = 64'd99999000000000;  e_size[2] = 7; e_side[2] = 1;

        #100;
        for (m = 0; m < 3; m = m + 1) send_msg(m);    // 一筆接一筆，後兩筆要等

        wait (n_got == 81);
        wait (!tx_busy);

        for (m = 0; m < 3; m = m + 1) begin
            base = 27 * m;

            // 1. 起始位元組
            if (got[base] !== 8'h5A) begin
                errors = errors + 1;
                $display("FAIL frame %0d: sync = %h", m, got[base]);
            end

            // 2. byte 1〜26 全部 XOR 應為 0
            x = 8'd0;
            for (k = 1; k <= 26; k = k + 1) x = x ^ got[base + k];
            if (x !== 8'd0) begin
                errors = errors + 1;
                $display("FAIL frame %0d: checksum", m);
            end

            // 3. 把小端序 bytes 組回欄位
            g_seq  = {got[base+4],  got[base+3],  got[base+2],  got[base+1]};
            g_px9  = {got[base+12], got[base+11], got[base+10], got[base+9],
                      got[base+8],  got[base+7],  got[base+6],  got[base+5]};
            g_size = {got[base+16], got[base+15], got[base+14], got[base+13]};

            if (g_seq !== e_seq[m] || g_px9 !== e_px9[m] ||
                g_size !== e_size[m] || got[base+25] !== e_side[m]) begin
                errors = errors + 1;
                $display("FAIL frame %0d: seq=%0d px9=%0d size=%0d side=%0d",
                         m, g_seq, g_px9, g_size, got[base+25]);
            end
        end
        if (errors == 0) $display("PASS: 3 report frames (81 bytes) correct");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
