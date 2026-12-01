import numpy as np
import torch
from torch.utils import benchmark

RUNS = 1000
B = 1
N = 512
D = 64
SEED = 42
LANES = 8

# FP8 E4M3 code -> value * 2^9 (every E4M3 value is a whole number in steps of 2^-9)
FP8_TABLE = (torch.arange(256, dtype=torch.uint8).view(torch.float8_e4m3fn).double() * 2**9).nan_to_num(0).long()
# non-negative FP8 values * 2^25, in code order 0..126, for rounding the output
FP8_LEVELS = FP8_TABLE[:127] * 2**16

# exp(-x / 64) with 1.0 = 65536, rounded down, must match softmax_exp.vh (x in steps of 1/8)
EXP_TABLE = torch.tensor([int(65536 * np.exp(-x / 64)) for x in range(1024)], dtype=torch.int64)
CAUSAL = torch.ones(N, N, dtype=torch.bool).tril()

# fixed point (25 fractional bits) -> FP8 code, round to nearest, ties to even (fp8_encode)
def encode_fp8(x):
    magnitude = x.abs().clamp(max=448 * 2**25)
    hi = torch.searchsorted(FP8_LEVELS, magnitude).clamp(max=126)
    lo = (hi - 1).clamp(min=0)
    to_hi = FP8_LEVELS[hi] - magnitude
    to_lo = magnitude - FP8_LEVELS[lo]
    code = torch.where((to_hi < to_lo) | ((to_hi == to_lo) & (hi % 2 == 0)), hi, lo)
    return code | ((x < 0).long() << 7)

# same integer math as QK_matmul -> softmax -> PV_matmul
def attention(Q, K, V):
    Q, K, V = FP8_TABLE[Q.long()], FP8_TABLE[K.long()], FP8_TABLE[V.long()]
    S = Q @ K.T
    m = S.masked_fill(~CAUSAL, S.min()).amax(dim=1, keepdim=True)
    W = EXP_TABLE[((m - S) >> 15).clamp(0, 1023)].masked_fill(~CAUSAL, 0)
    total = W.sum(dim=1, keepdim=True)
    reciprocal = ((1 << 32) // total + 1) & 0x1FFFF
    P = ((W * reciprocal) >> 16) & 0x1FFFF
    P = P - (P * total > (W << 16)).long()
    return encode_fp8(P @ V)

# exact causal attention on the same FP8 values, used only to measure accuracy
def reference_attention(Q, K, V):
    Q, K, V = (FP8_TABLE[M.long()].double() / 2**9 for M in (Q, K, V))
    scores = (Q @ K.T / 8).masked_fill(~CAUSAL, float("-inf"))
    return torch.softmax(scores, dim=-1) @ V

# query.mem: one byte per line. key.mem / value.mem: LANES rows per line, last lane first
def write_mem_files(Q, K, V):
    Q, K, V = Q.tolist(), K.tolist(), V.tolist()
    with open("query.mem", "w") as f:
        f.writelines(f"{q:02x}\n" for row in Q for q in row)
    for name, M in (("key.mem", K), ("value.mem", V)):
        with open(name, "w") as f:
            for k in range(D):
                for g in range(0, N, LANES):
                    f.write("".join(f"{M[r][k]:02x}" for r in range(g + LANES - 1, g - 1, -1)) + "\n")

# FP8 inputs, kept as raw E4M3 codes
torch.manual_seed(SEED)

Q = (torch.randn(B, N, D) * 2).to(torch.float8_e4m3fn).view(torch.uint8)
K = (torch.randn(B, N, D) * 2).to(torch.float8_e4m3fn).view(torch.uint8)
V = (torch.randn(B, N, D) * 64).clamp(-448, 448).to(torch.float8_e4m3fn).view(torch.uint8)

write_mem_files(Q[0], K[0], V[0])

output = attention(Q[0], K[0], V[0])
output_values = FP8_TABLE[output].double() / 2**9
np.savetxt("expected_o.csv", output_values.numpy(), fmt="%.9g", delimiter=",")
with open("expected_o.mem", "w") as f:
    f.writelines(f"{code:02x}\n" for code in output.flatten().tolist())

reference = reference_attention(Q[0], K[0], V[0])
error = (output_values - reference).abs()
step = 2.0 ** (torch.log2(reference.abs().clamp(min=2**-6)).floor() - 3)

# actual benchmark (CPU, integer math)
run = lambda: attention(Q[0], K[0], V[0])

timer = benchmark.Timer(stmt="run()", globals={"run": run}, num_threads=torch.get_num_threads())
timer.timeit(RUNS) # warmup
result = timer.timeit(RUNS)

# measurements (causal half only; the divide by sqrt(d) is inside the exp table)
latency = result.mean
scores = B * N * (N + 1) // 2
matmul_ops = 4 * D * scores
softmax_ops = 3 * scores
ops = matmul_ops + softmax_ops

print(f"Device:           cpu")
print(f"Latency:          {latency * 1e6:.2f} us")
print(f"Token throughput: {B * N / latency:,.2f} tokens/s")
print(f"Operations:       {ops:,}")
print(f"Compute:          {ops / latency / 1e9:.2f} GOP/s")
print(f"Max error:        {error.max().item():.3f}")
print(f"Mean error:       {error.mean().item():.3f}")
print(f"Within 1 FP8 step: {100 * (error <= step).double().mean().item():.2f}%")