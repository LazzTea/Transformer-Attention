# Transformer Attention on FPGA

Basic attention circuit in Verilog.

## Build

1. Make a Vivado project for `xc7a35tcpg236-1`.
2. Add the `.v` files in the main folder, `softmax_exp.vh`, and the `.mem` files in `data/`.
3. Add `basys3.xdc` and set `top` as the top module.
4. Generate the bitstream.

## Run

1. Turn switch 0 off and program the board.
2. Run `python tools/read_uart.py COMX data/expected_o.csv` (you can find the com port with device manager).
3. Press the right button, then turn switch 0 on.

It should print `PASS`.
