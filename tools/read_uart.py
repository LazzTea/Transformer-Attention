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
mismatches = np.count_nonzero(o != expected)

print(f"Cycles:     {cycles:,}")
print(f"Latency:    {cycles / CLOCK * 1e6:.2f} us")
print(f"Mismatches: {mismatches} / {N * D}")
print("PASS" if mismatches == 0 else "FAIL")
