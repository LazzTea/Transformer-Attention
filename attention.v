module attention #(
  parameter N = 512,
  parameter D = 64,
  parameter LANES = 8,
  parameter QUERY_FILE = "data/query.mem",
  parameter KEY_FILE = "data/key.mem",
  parameter VALUE_FILE = "data/value.mem"
) (
  input wire clk,
  input wire rst_btn,

  input wire ready
);


(* ASYNC_REG = "TRUE" *) 
reg [1:0] rst_ff = 2'b11;

always @(posedge clk or posedge rst_btn) begin
  if (rst_btn)
    rst_ff <= 2'b11;
  else
    rst_ff <= {rst_ff[0], 1'b0};
end

wire rst = rst_ff[1];


// In/Out QK
wire [LANES*(17+$clog2(D))-1:0] s;            // qk_scores
wire [LANES-1:0]                s_valid;      // qk_lane_valid
wire [$clog2(N)-1:0]            j_out;        // qk_column_start
wire                            s_valid_row;  // qk_row_end
wire                            qk_done;      // useless?

// In/Out Softmax
// wire [LANES * SCORE_WIDTH - 1:0] qk_scores,
// wire [LANES-1:0] qk_lane_valid,
// wire [$clog2(ROW_LENGTH)-1:0] qk_column_start,
// wire qk_row_end,

// reg [17 * LANES - 1:0] probabilities,
// reg probabilities_valid,
// reg [LANES-1:0] probability_lane_valid,
// reg [$clog2(ROW_LENGTH)-1:0] probability_row,
// reg [LANES * $clog2(ROW_LENGTH)-1:0] probability_columns,
// reg probability_row_end

// In/Out PV
wire                        p_valid;      // probabilities_valid
wire [$clog2(N)-1:0]        p_row;        // probability_row
wire [LANES*$clog2(N)-1:0]  p_col;        // probability_columns
wire [LANES*17-1:0]         p;            // probabilities
wire [LANES-1:0]            p_lane_valid; // probability_lane_valid
wire                        p_row_end;    // probability_row_end

wire [LANES*25-1:0]         o;
wire [LANES-1:0]            o_valid;
wire [$clog2(N)-1:0]        o_row;
wire [$clog2(D)-1:0]        o_col;

wire pv_done;

QK_matmul #(
  .N(N), .D(D), .LANES(LANES),
  .QUERY_FILE(QUERY_FILE),
  .KEY_FILE(KEY_FILE)
) qk (
  .clk(clk), .rst(rst), .ready(ready),

  .s(s), .valid(s_valid),
  .j_out(j_out), .valid_row(s_valid_row), .done(qk_done)
);

softmax #(
  .ROW_LENGTH(N), .DEPTH(D), .LANES(LANES)
) sm (
  .clk(clk), .rst(rst),
  .qk_scores(s), .qk_lane_valid(s_valid), 
  .qk_column_start(j_out), .qk_row_end(s_valid_row),

  .probabilities(p), .probabilities_valid(p_valid),
  .probability_lane_valid(p_lane_valid), .probability_row(p_row),
  .probability_columns(p_col), .probability_row_end(p_row_end)
);

PV_matmul #(
  .N(N), .D(D), .LANES(LANES),
  .VALUE_FILE(VALUE_FILE)
) pv (
  .clk(clk), .rst(rst),

  .p_valid(p_valid), .p_row(p_row), .p_col(p_col),
  .p(p), .p_lane_valid(p_lane_valid), .p_row_end(p_row_end),

  .o(o), .o_valid(o_valid),
  .o_row(o_row), .o_col(o_col),
  .pv_done(pv_done)
);

// Need to Address Output


endmodule