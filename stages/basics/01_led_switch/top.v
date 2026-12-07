module top (
    input  wire [15:0] SW,
    output wire [15:0] LED
);
    assign LED = SW;
endmodule
