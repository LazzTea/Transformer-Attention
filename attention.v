module attention #(
  parameter N = 512,
  parameter D = 64,
  parameter LANES = 8,
  parameter QUERY_FILE = "query.mem",
  parameter KEY_FILE = "key.mem",
  parameter VALUE_FILE = "value.mem"
) (
  input wire clk,
  input wire rst_btn,

  input wire ready,

  output wire done
);

localparam SW = 37 + $clog2(D);
localparam O_WORDS = N * D / 4;
localparam OW = $clog2(O_WORDS);


(* ASYNC_REG = "TRUE" *)
reg [1:0] rst_ff = 2'b11;

always @(posedge clk or posedge rst_btn) begin
  if (rst_btn)
    rst_ff <= 2'b11;
  else
    rst_ff <= {rst_ff[0], 1'b0};
end

wire rst = rst_ff[1];

// the start button is not timed to the clock either
(* ASYNC_REG = "TRUE" *)
reg [1:0] ready_ff = 2'b00;

always @(posedge clk) begin
  ready_ff <= {ready_ff[0], ready};
end

wire start = ready_ff[1];


// In/Out QK
wire [LANES*SW-1:0]             s;            // qk_scores
wire [LANES-1:0]                s_valid;      // qk_lane_valid
wire [$clog2(N)-1:0]            j_out;        // qk_column_start
wire                            s_valid_row;  // qk_row_end
wire                            qk_done;      // not used

// In/Out PV
wire                        p_valid;      // probabilities_valid
wire [$clog2(N)-1:0]        p_row;        // probability_row
wire [LANES*$clog2(N)-1:0]  p_col;        // probability_columns
wire [LANES*17-1:0]         p;            // probabilities
wire [LANES-1:0]            p_lane_valid; // probability_lane_valid
wire                        p_row_end;    // probability_row_end

wire [LANES*8-1:0]          o;            // LANES FP8 codes
wire [LANES-1:0]            o_valid;
wire [$clog2(N)-1:0]        o_row;
wire [$clog2(D)-1:0]        o_col;

wire pv_done;

QK_matmul #(
  .N(N), .D(D), .LANES(LANES),
  .QUERY_FILE(QUERY_FILE),
  .KEY_FILE(KEY_FILE)
) qk (
  .clk(clk), .rst(rst), .ready(start),

  .s(s), .valid(s_valid),
  .j_out(j_out), .valid_row(s_valid_row), .done(qk_done)
);

softmax #(
  .ROW_LENGTH(N), .DEPTH(D), .LANES(LANES), .SCORE_WIDTH(SW)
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
  .done(pv_done)
);

assign done = pv_done;


// Output: write each beat of LANES FP8 codes into the O memory, 32 bits per cycle
reg [LANES*8-1:0] beat;
reg [OW-1:0] beat_addr;
reg [7:0] words_left = 0;

reg o_we = 0;
reg [OW-1:0] o_waddr;
reg [31:0] o_wdata;

always @(posedge clk) begin
  o_we <= 0;

  if (|o_valid) begin
    o_we <= 1;
    o_waddr <= (o_row * D + o_col) / 4;
    o_wdata <= o[31:0];

    beat <= o >> 32;
    beat_addr <= (o_row * D + o_col) / 4 + 1;
    words_left <= LANES / 4 - 1;
  end else if (words_left != 0) begin
    o_we <= 1;
    o_waddr <= beat_addr;
    o_wdata <= beat[31:0];

    beat <= beat >> 32;
    beat_addr <= beat_addr + 1;
    words_left <= words_left - 1;
  end
end

// read side: JTAG-to-AXI -> AXI BRAM Controller, from the block design "readback"
wire [31:0] o_bram_addr;
wire        o_bram_clk;
wire [31:0] o_bram_din;
wire [31:0] o_bram_dout;
wire        o_bram_en;
wire        o_bram_rst;
wire [3:0]  o_bram_we;

o_memory #(.WORDS(O_WORDS)) om (
  .clk(clk),

  .write_en(o_we), .write_addr(o_waddr), .write_data(o_wdata),

  .bram_clk(o_bram_clk), .bram_en(o_bram_en),
  .bram_addr(o_bram_addr), .bram_dout(o_bram_dout)
);

readback_wrapper bd (
  .clk(clk), .resetn(!rst),

  .o_bram_addr(o_bram_addr), .o_bram_clk(o_bram_clk),
  .o_bram_din(o_bram_din), .o_bram_dout(o_bram_dout),
  .o_bram_en(o_bram_en), .o_bram_rst(o_bram_rst), .o_bram_we(o_bram_we)
);

endmodule