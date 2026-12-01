module PV_matmul #(
  parameter N = 64,
  parameter D = 64,
  parameter LANES = 8,
  parameter VALUE_FILE = ""
)
(
  input wire clk,
  input wire rst,

  input wire p_valid,
  input wire [$clog2(N)-1:0] p_row,
  input wire [LANES*$clog2(N)-1:0] p_col,
  input wire [LANES*17-1:0] p,
  input wire [LANES-1:0] p_lane_valid,
  input wire p_row_end,

  output reg [LANES*8-1:0] o,
  output reg [LANES-1:0] o_valid,
  output reg [$clog2(N)-1:0] o_row,
  output reg [$clog2(D)-1:0] o_col,

  output reg done
);

localparam SW = 36;   
localparam PW = 36;   
localparam CW = $clog2(N);
localparam GROUPS = N / LANES;

reg [8*LANES-1:0] VT [0:D*GROUPS-1];

reg [17*LANES-1:0] p_buf [0:2*GROUPS-1];

initial begin
  $readmemh(VALUE_FILE, VT);
end

reg w_bank = 0;
reg [1:0] full = 0;
reg [CW-1:0] bank_row [0:1];
reg [CW-1:0] bank_last [0:1];

wire [CW-1:0] w_group = p_col[CW-1:0] / LANES;

reg running = 0;
reg r_bank = 0;
reg [CW-1:0] g = 0;
reg [$clog2(D)-1:0] c = 0;
reg [CW-1:0] cur_row;
reg [CW-1:0] cur_last;

// pipeline: 1 = memory read, 2 = multiply, 3 = sum lanes
reg vld_1 = 0, vld_2 = 0, vld_3 = 0;
reg first_1, first_2, first_3;
reg last_1, last_2, last_3;
reg [$clog2(D)-1:0] c_1, c_2, c_3;
reg [CW-1:0] row_1, row_2, row_3;

reg [17*LANES-1:0] p_masked;
reg [17*LANES-1:0] p_word;
reg [8*LANES-1:0] v_word;
reg signed [PW-1:0] prod [0:LANES-1];
reg signed [SW-1:0] lane_sum;
reg signed [SW-1:0] o_acc [0:D-1];

reg signed [SW-1:0] tree;
wire signed [SW-1:0] o_new = (first_3 ? 0 : o_acc[c_3]) + lane_sum;

integer l;

// Control
always @(posedge clk or posedge rst) begin
  if (rst) begin
    w_bank <= 0;
    full <= 0;

    running <= 0;
    r_bank <= 0;
    g <= 0;
    c <= 0;

    vld_1 <= 0;
    vld_2 <= 0;
    vld_3 <= 0;

    o_valid <= 0;
    done <= 0;
  end
  else begin
    o_valid <= 0;

    // a whole row of probabilities is in the write bank
    if (p_valid && p_row_end) begin
      full[w_bank] <= 1;
      bank_row[w_bank] <= p_row;
      bank_last[w_bank] <= w_group;
      w_bank <= !w_bank;
    end

    // Calculate the Indexes
    if (!running) begin
      if (full[r_bank]) begin
        running <= 1;
        g <= 0;
        c <= 0;
        cur_row <= bank_row[r_bank];
        cur_last <= bank_last[r_bank];
      end
    end else begin
      if (c == D - 1) begin
        c <= 0;
        if (g == cur_last) begin
          running <= 0;
          full[r_bank] <= 0;
          r_bank <= !r_bank;
        end else begin
          g <= g + 1;
        end
      end else begin
        c <= c + 1;
      end
    end

    vld_1 <= running;
    vld_2 <= vld_1;
    vld_3 <= vld_2;

    // send LANES finished columns at a time
    if (vld_3 && last_3 && (c_3 % LANES == LANES - 1)) begin
      o_valid <= {LANES{1'b1}};
      o_row <= row_3;
      o_col <= c_3 - (LANES - 1);
      if (c_3 == D - 1 && row_3 == N - 1)
        done <= 1;
    end
  end
end

wire [LANES*PW-1:0] pv;

genvar m;
generate
  for (m = 0; m < LANES; m = m + 1) begin : lane
    fp8_fixed_mul u_mul (
      .p(p_word[17*m +: 17]),
      .v(v_word[8*m +: 8]),

      .pv(pv[PW*m +: PW])
    );
  end
endgenerate

// O value to FP8
wire [7:0] o_fp8;

fp8_encode u_encode (
  .x(o_new),
  .f(o_fp8)
);

// Datapath
always @* begin
  tree = 0;
  for (l = 0; l < LANES; l = l + 1)
    tree = tree + prod[l];
end

always @(posedge clk) begin
  // store incoming probabilities, masked lanes as 0
  for (l = 0; l < LANES; l = l + 1)
    p_masked[17*l +: 17] = p_lane_valid[l] ? p[17*l +: 17] : 17'd0;
  if (p_valid)
    p_buf[w_bank*GROUPS + w_group] <= p_masked;

  // Step 1: Load Data
  p_word <= p_buf[r_bank*GROUPS + g];
  v_word <= VT[c*GROUPS + g];
  {first_1, last_1, c_1, row_1} <= {g == 0, g == cur_last, c, cur_row};

  // Step 2: Multiply
  for (l = 0; l < LANES; l = l + 1)
    prod[l] <= $signed(pv[PW*l +: PW]);
  {first_2, last_2, c_2, row_2} <= {first_1, last_1, c_1, row_1};

  // Step 3: Sum the lanes
  lane_sum <= tree;
  {first_3, last_3, c_3, row_3} <= {first_2, last_2, c_2, row_2};

  // Step 4: Accumulate column c across the row's groups
  if (vld_3) begin
    o_acc[c_3] <= o_new;
    if (last_3)
      o[8*(c_3 % LANES) +: 8] <= o_fp8;
  end
end

endmodule