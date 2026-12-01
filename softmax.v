module softmax #(
  parameter ROW_LENGTH = 64,
  parameter DEPTH = 64,
  parameter LANES = 8,
  parameter SCORE_WIDTH = 37 + $clog2(DEPTH)   // FP8 Q x K scores, 18 fractional bits
) 
(
  input wire clk,
  input wire rst,

  input wire [LANES * SCORE_WIDTH - 1:0] qk_scores,
  input wire [LANES-1:0] qk_lane_valid,
  input wire [$clog2(ROW_LENGTH)-1:0] qk_column_start,
  input wire qk_row_end,

  // lane zero goes in the lowest bits  
  output reg [17 * LANES - 1:0] probabilities,
  output reg probabilities_valid,
  output reg [LANES-1:0] probability_lane_valid,
  output reg [$clog2(ROW_LENGTH)-1:0] probability_row,
  output reg [LANES * $clog2(ROW_LENGTH)-1:0] probability_columns,
  output reg probability_row_end
);

localparam COLUMN_WIDTH = $clog2(ROW_LENGTH);
localparam GROUPS = ROW_LENGTH / LANES;
localparam GROUP_WIDTH = $clog2(GROUPS);
localparam SUM_WIDTH = 17 + COLUMN_WIDTH;
localparam signed [SCORE_WIDTH-1:0] MIN_SCORE = {1'b1, {(SCORE_WIDTH-1){1'b0}}};

localparam IDLE = 0, READ_SCORES = 1, SUM_WEIGHTS = 2, DIVIDE = 3, OUTPUT = 4;
reg [2:0] state;

// keep the incoming row and the finished row in separate banks
reg [LANES * SCORE_WIDTH-1:0] row_scores [0:2*GROUPS-1];
reg [LANES-1:0] score_masks [0:2*GROUPS-1];

reg input_bank;
reg [COLUMN_WIDTH-1:0] input_row;
reg signed [SCORE_WIDTH-1:0] input_max;
reg signed [SCORE_WIDTH-1:0] group_max;
reg signed [SCORE_WIDTH-1:0] input_score;

wire [GROUP_WIDTH-1:0] input_group = qk_column_start / LANES;
wire [GROUP_WIDTH:0] write_address = input_bank * GROUPS + input_group;  

integer input_lane;

// update the row max with the incoming scores
always @* begin
  group_max = input_max;

  for (input_lane = 0; input_lane < LANES; input_lane = input_lane + 1) begin
    input_score = qk_scores[SCORE_WIDTH * input_lane +: SCORE_WIDTH];
    if (qk_lane_valid[input_lane] && input_score > group_max)
      group_max = input_score;
  end
end

// save the incomming scores and lane mask
always @(posedge clk) begin
  if (!rst && (|qk_lane_valid)) begin
    row_scores[write_address] <= qk_scores;
    score_masks[write_address] <= qk_lane_valid;
  end
end

reg row_bank;
reg [COLUMN_WIDTH-1:0] row_number;
reg [GROUP_WIDTH-1:0] last_group;
reg [GROUP_WIDTH-1:0] group_index;
reg signed [SCORE_WIDTH-1:0] max_score;

wire [GROUP_WIDTH-1:0] next_group = group_index + 1'b1;
wire [GROUP_WIDTH-1:0] score_read_group = state == READ_SCORES ? group_index : next_group;
wire [GROUP_WIDTH:0] read_address = row_bank * GROUPS + score_read_group;

reg [LANES * SCORE_WIDTH-1:0] group_scores;
reg [LANES-1:0] group_mask;

reg [17 * LANES-1:0] row_weights [0:GROUPS-1];
reg [LANES-1:0] weight_masks [0:GROUPS-1];

reg [17 * LANES-1:0] output_weights;
reg [LANES-1:0] output_mask;  

// regenerate this table if depth changes
`include "softmax_exp.vh"

// the exp table is indexed by (max - score) with 3 of the 18 fractional bits kept
localparam EXP_SHIFT = 15;
localparam EXP_ENTRIES = 1024;

reg signed [SCORE_WIDTH-1:0] score;
reg [SCORE_WIDTH-1:0] exp_input;
reg [17 * LANES-1:0] exp_weights;
reg [SUM_WIDTH-1:0] weight_sum;
reg [SUM_WIDTH-1:0] next_weight_sum;
integer score_lane;

// look up the weights for this group and add them to the row sum
always @* begin
  exp_weights = 0;
  next_weight_sum = weight_sum;

  for (score_lane = 0; score_lane < LANES; score_lane = score_lane + 1) begin
    score = group_scores[SCORE_WIDTH * score_lane +: SCORE_WIDTH];
    exp_input = (max_score - score) >>> EXP_SHIFT;
    if (group_mask[score_lane] && exp_input < EXP_ENTRIES)
      exp_weights[17 * score_lane +: 17] = exp_score(exp_input[9:0]);
    next_weight_sum = next_weight_sum + exp_weights[17 * score_lane +: 17];
  end
end

// calculate one reciprocal bit per clock
reg [5:0] divide_bits;
reg [SUM_WIDTH-1:0] remainder;
reg [16:0] reciprocal;

wire [SUM_WIDTH:0] shifted_remainder = {remainder, 1'b0};
wire quotient_bit = shifted_remainder >= {1'b0, weight_sum};
wire [16:0] next_reciprocal = {reciprocal[15:0], quotient_bit};

// read score groups and store weights for output 
always @(posedge clk) begin
  if (state == READ_SCORES || (state == SUM_WEIGHTS && group_index != last_group)) begin
    group_scores <= row_scores[read_address];
    group_mask <= score_masks[read_address];
  end

  if (state == SUM_WEIGHTS) begin
    row_weights[group_index] <= exp_weights;
    weight_masks[group_index] <= group_mask;
  end

  // load the first wieght group before output starts
  if (state == DIVIDE && divide_bits == 1) begin
    output_weights <= row_weights[0];
    output_mask <= weight_masks[0];
  end else if (state == OUTPUT && group_index != last_group) begin
    output_weights <= row_weights[next_group];
    output_mask <= weight_masks[next_group];
  end
end

reg [COLUMN_WIDTH-1:0] output_column;
reg [16:0] weight;
reg [33:0] scaled_weight;
reg [16:0] probability;
reg [SUM_WIDTH+16:0] scaled_probability;
integer output_lane;

// track incoming rows and step through normalization and output
always @(posedge clk or posedge rst) begin
  if (rst) begin
    state <= IDLE;
    input_bank <= 0;
    input_row <= 0;
    input_max <= MIN_SCORE;

    probabilities <= 0;
    probabilities_valid <= 0;
    probability_lane_valid <= 0;
    probability_row <= 0;
    probability_columns <= 0;
    probability_row_end <= 0;
  end else begin
    probabilities_valid <= 0;
    probability_lane_valid <= 0;
    probability_row_end <= 0;

    // switch banks when the incoming row ends
    input_max <= group_max;
    if (qk_row_end) begin
      input_max <= MIN_SCORE;
      input_bank <= !input_bank;
      input_row <= input_row + 1'b1;
    end  

    case (state)
      IDLE: begin
        if (qk_row_end) begin
          row_bank <= input_bank;
          row_number <= input_row;
          last_group <= input_group;
          max_score <= group_max;
          group_index <= 0;
          weight_sum <= 0;
          state <= READ_SCORES;
        end
      end

      READ_SCORES: state <= SUM_WEIGHTS;

      SUM_WEIGHTS: begin
        weight_sum <= next_weight_sum;

        if (group_index == last_group) begin
          group_index <= 0;
          remainder <= 1;
          reciprocal <= 0;
          divide_bits <= 32;
          state <= DIVIDE;
        end else begin
          group_index <= next_group;
        end
      end

      DIVIDE: begin
        if (quotient_bit)
          remainder <= shifted_remainder - weight_sum;
        else
          remainder <= shifted_remainder;

        reciprocal <= next_reciprocal;
        divide_bits <= divide_bits - 1'b1;

        if (divide_bits == 1) begin
          reciprocal <= next_reciprocal + 1'b1; // round the reciprocal above its exact value
          state <= OUTPUT;
        end
      end

      OUTPUT: begin
        probabilities_valid <= 1;
        probability_lane_valid <= output_mask;
        probability_row <= row_number;
        probability_row_end <= group_index == last_group;

        for (output_lane = 0; output_lane < LANES; output_lane = output_lane + 1) begin
          output_column = group_index * LANES + output_lane;
          probability_columns[COLUMN_WIDTH * output_lane +: COLUMN_WIDTH] <= output_column;

          weight = output_weights[17 * output_lane +: 17];
          scaled_weight = weight * reciprocal;
          probability = scaled_weight >> 16;
          scaled_probability = probability * weight_sum;

          // subtract one if the estimated probability is too high
          if (scaled_probability > {weight, 16'b0})
            probability = probability - 1'b1;

          probabilities[17 * output_lane +: 17] <= probability;
        end

        if (group_index == last_group)
          state <= IDLE;
        else
          group_index <= next_group;
      end
    endcase
  end
end

endmodule