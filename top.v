module top #(
  parameter N = 512,
  parameter D = 64,
  parameter LANES = 8,
  parameter UART_DIVIDE = 25
) (
  input wire clk,
  input wire rst_btn,
  input wire ready,

  output wire tx,
  output wire led_done
);

localparam WORDS = N * D / LANES;
localparam BYTES = 4 + N * D;

wire [LANES*25-1:0]   o;
wire [LANES-1:0]      o_valid;
wire [$clog2(N)-1:0]  o_row;
wire [$clog2(D)-1:0]  o_col;
wire                  done;

attention #(.N(N), .D(D), .LANES(LANES)) attn (
  .clk(clk), .rst_btn(rst_btn), .ready(ready),
  .o(o), .o_valid(o_valid), .o_row(o_row), .o_col(o_col), .pv_done(done)
);

assign led_done = done;

// round each output to a byte
reg [8*LANES-1:0] o_bytes;
reg [24:0] rounded;
integer l;

always @* begin
  for (l = 0; l < LANES; l = l + 1) begin
    rounded = o[25*l +: 25] + 25'd32768;
    o_bytes[8*l +: 8] = rounded[23:16];
  end
end

// store the results
reg [8*LANES-1:0] results [0:WORDS-1];
reg [8*LANES-1:0] word;

reg [31:0] cycles = 0;
reg started = 0;
reg sending = 0;
reg [$clog2(BYTES)-1:0] n = 0;

wire [$clog2(BYTES)-1:0] result = n - 4;
wire [$clog2(LANES)-1:0] lane = result % LANES;

reg tx_start = 0;
reg [7:0] tx_data = 0;
wire tx_busy;

// send the cycle count, then the results
reg [7:0] next_byte;

always @* begin
  case (n)
    0: next_byte = cycles[7:0];
    1: next_byte = cycles[15:8];
    2: next_byte = cycles[23:16];
    3: next_byte = cycles[31:24];
    default: next_byte = word[8*lane +: 8];
  endcase
end

always @(posedge clk) begin
  if (|o_valid)
    results[o_row * (D / LANES) + o_col / LANES] <= o_bytes;
  word <= results[result / LANES];
end

always @(posedge clk) begin
  tx_start <= 0;

  if (rst_btn) begin
    cycles <= 0;
    started <= 0;
    sending <= 0;
    n <= 0;
  end else begin
    if (ready)
      started <= 1;
    if (started && !done)
      cycles <= cycles + 1;

    if (done && n == 0)
      sending <= 1;

    if (sending && !tx_busy && !tx_start) begin
      tx_start <= 1;
      tx_data <= next_byte;
      n <= n + 1;
      if (n == BYTES - 1)
        sending <= 0;
    end
  end
end

uart #(.CLOCK_DIVIDE(UART_DIVIDE)) uart_ (
  .clk(clk), .rst(rst_btn), .rx(1'b1),
  .tx(tx), .transmit(tx_start), .tx_byte(tx_data),
  .received(), .rx_byte(), .is_receiving(),
  .is_transmitting(tx_busy), .recv_error()
);

endmodule
