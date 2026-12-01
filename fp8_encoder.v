module fp8_encode (
    input  wire signed [35:0] x,

    output wire [7:0] f
);

wire sign = x[35];
wire [35:0] magnitude = sign ? -x : x;

// position of the leading 1
reg [5:0] lead;
integer i;

always @* begin
    lead = 0;
    for (i = 0; i < 36; i = i + 1)
        if (magnitude[i]) lead = i;
end

// keep 4 significant bits for normals; subnormals keep steps of 2^-9 (bit 16)
wire [5:0] shift = (lead > 19) ? lead - 6'd3 : 6'd16;

wire [35:0] kept      = magnitude >> shift;
wire [35:0] remainder = magnitude & ((36'd1 << shift) - 1);
wire [35:0] half      = 36'd1 << (shift - 1);

wire round_up = (remainder > half) || (remainder == half && kept[0]);

// {exponent, mantissa}: a carry out of the mantissa moves into the exponent
wire [8:0] exp_mant = ((shift - 6'd16) << 3) + kept[3:0] + round_up;

assign f = {sign, (exp_mant > 9'd126) ? 7'd126 : exp_mant[6:0]};

endmodule