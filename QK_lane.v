module qk_lane #(parameter SW = 43)
(
  input wire clk,
  input wire rst,

  input wire [7:0] q,
  input wire [7:0] kt,

  input wire first,
  input wire last,
  input wire vld,
  input wire mask,

  output reg [SW-1:0] s,
  output reg valid
);

reg signed [SW-1:0] sum;

wire signed [36:0] p;

fp8_mul m (q, kt, p);

wire signed [SW-1:0] acc = first ? p : sum + p;

always @(posedge clk or posedge rst) begin
  if (rst) begin
    valid <= 0;
  end

  else begin
    valid <= 0;

    // Step 3: Multiply & Store S
    if (vld) begin
      sum <= acc;
      if (last) begin
        s <= acc;
        valid <= mask;
      end
    end
  end
end

endmodule