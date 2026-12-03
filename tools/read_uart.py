import csv
import sys
import numpy as np
import serial

N = 512
D = 64
CLOCK = 100e6

port = sys.argv[1]
expected = np.loadtxt(sys.argv[2] if len(sys.argv) > 2 else "expected_o.csv", delimiter=",", dtype=np.int64)

print(f"waiting on {port}, press ready on the board")
with serial.Serial(port, 1000000, timeout=60) as s:
    data = s.read(4 + N * D)

if len(data) != 4 + N * D:
    sys.exit(f"only got {len(data)} of {4 + N * D} bytes")

cycles = int.from_bytes(data[:4], "little")
o = np.frombuffer(data[4:], dtype=np.int8).reshape(N, D)
rows, cols = np.nonzero(o != expected)
mismatches = len(rows)
latency = cycles / CLOCK * 1e6
token_throughput = (N / (latency)) * 1e6

mismatch_file = "uart_mismatches.csv"
with open(mismatch_file, "w", newline="", encoding="utf-8") as f:
    writer = csv.writer(f)
    writer.writerow(["row", "column", "expected", "actual"])
    for row, col in zip(rows, cols):
        writer.writerow([row, col, expected[row, col], o[row, col]])

print(f"Cycles:     {cycles:,}")
print(f"Latency:    {cycles / CLOCK * 1e6:.2f} us")
print(f"Token Throughput: {token_throughput}")
print(f"Mismatches: {mismatches} / {N * D}")
print(f"Mismatch report: {mismatch_file}")
print(f"Accuracy : {(1-(mismatches / N*D)) * 100}%")
print("PASS" if mismatches == 0 else "FAIL")
