module top (
    input  wire        CLK100MHZ,
    output wire [15:0] LED
);
    wire clk100, clk50, clk200, locked;

    // Clocking Wizard 產生的 MMCM
    clk_wiz_0 u_clk (
        .clk_in1 (CLK100MHZ),
        .clk_out1(clk100),
        .clk_out2(clk50),
        .clk_out3(clk200),
        .locked  (locked)
    );

    // 三個一模一樣的計數器，分別跑在三個時脈上
    reg [26:0] c50 = 0, c100 = 0, c200 = 0;
    always @(posedge clk50)  c50  <= c50  + 1'b1;
    always @(posedge clk100) c100 <= c100 + 1'b1;
    always @(posedge clk200) c200 <= c200 + 1'b1;

    // 同一個位元：時脈越快，閃得越快
    assign LED = {locked, 12'd0, c200[26], c100[26], c50[26]};
endmodule
