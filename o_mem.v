module o_memory #(
    parameter WORDS = 8192
) (
    input wire clk,

    input wire write_en,
    input wire [$clog2(WORDS)-1:0] write_addr,
    input wire [31:0] write_data,

    input wire bram_clk,
    input wire bram_en,
    input wire [31:0] bram_addr,
    output reg [31:0] bram_dout
);

reg [31:0] mem [0:WORDS-1];

always @(posedge clk) begin
    if (write_en)
        mem[write_addr] <= write_data;
end

always @(posedge bram_clk) begin
    if (bram_en)
        bram_dout <= mem[bram_addr[$clog2(WORDS)+1:2]];
end

endmodule