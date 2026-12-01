module fp8_fixed_mul (
    input  wire [16:0] p,
    input  wire [7:0]  v,

    output wire signed [35:0] pv
);

wire v_sign = v[7];

wire [3:0] v_exp = v[6:3];

// subnormals have no hidden 1 and use exponent 1
wire [3:0] v_sig = {v_exp != 0, v[2:0]};

wire [3:0] v_e = (v_exp == 0) ? 4'd1 : v_exp;

// value = p * sig * 2^(v_e - 26), so shift by v_e - 1 for 25 fractional bits
wire [20:0] sig_product = p * v_sig;
wire [3:0] shift = v_e - 4'd1;

wire [34:0] magnitude = {14'd0, sig_product} << shift;

assign pv = v_sign ? -$signed({1'b0, magnitude}) : $signed({1'b0, magnitude});

endmodule