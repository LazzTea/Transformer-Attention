module fp8_mul (
    input  wire [7:0] a,
    input  wire [7:0] b,

    output wire signed [36:0] p
);

wire a_sign = a[7];
wire b_sign = b[7];

wire [3:0] a_exp = a[6:3];
wire [3:0] b_exp = b[6:3];

// subnormals have no hidden 1 and use exponent 1
wire [3:0] a_sig = {a_exp != 0, a[2:0]};
wire [3:0] b_sig = {b_exp != 0, b[2:0]};

wire [3:0] a_e = (a_exp == 0) ? 4'd1 : a_exp;
wire [3:0] b_e = (b_exp == 0) ? 4'd1 : b_exp;

// value = sig_product * 2^(a_e + b_e - 20), so shift by a_e + b_e - 2 for 18 fractional bits
wire [7:0] sig_product = a_sig * b_sig;
wire [4:0] shift = a_e + b_e - 5'd2;

wire [35:0] magnitude = {28'd0, sig_product} << shift;

assign p = (a_sign ^ b_sign) ? -$signed({1'b0, magnitude}) : $signed({1'b0, magnitude});

endmodule