import math
import numpy as np
import torch
from torch.utils import benchmark

DEVICE = "cuda"
RUNS = 1000
B = 1
N = 512
D = 64
SEED = 42
LANES = 8

def attention(Q, K, V):
    scores = Q @ K.transpose(-2, -1) / math.sqrt(D)
    future = torch.ones(N, N, dtype=torch.bool, device=Q.device).triu(1)
    scores = scores.masked_fill(future, float("-inf"))
    weights = torch.softmax(scores, dim=-1)
    return weights @ V

# exp(-x / 8) with 1.0 = 65536, must match softmax_exp.vh
def exp_score(x):
    return np.floor(65536.0 * np.exp(-x / 8.0) + 0.5).astype(np.int64)

# same integer math as QK_matmul -> softmax -> PV_matmul
def fixed_point_attention(Q, K, V):
    causal = np.tril(np.ones((N, N), dtype=bool))
    S = Q @ K.T
    m = np.where(causal, S, S.min()).max(axis=1, keepdims=True)
    W = np.where(causal, exp_score(np.where(causal, m - S, 0)), 0)
    total = W.sum(axis=1, keepdims=True)
    reciprocal = (((1 << 32) // total) + 1) & 0x1FFFF
    P = ((W * reciprocal) >> 16) & 0x1FFFF
    P = P - ((P * total) > (W << 16))
    return (P @ V + 32768) >> 16

# query.mem: one byte per line. key.mem / value.mem: LANES rows per line, last lane first
def write_mem_files(Q, K, V):
    with open("query.mem", "w") as f:
        f.writelines(f"{q & 0xFF:02x}\n" for q in Q.flatten())
    for name, M in (("key.mem", K), ("value.mem", V)):
        with open(name, "w") as f:
            for k in range(D):
                for g in range(0, N, LANES):
                    f.write("".join(f"{M[r][k] & 0xFF:02x}" for r in range(g + LANES - 1, g - 1, -1)) + "\n")

# INT8 values stored as FP32
torch.manual_seed(SEED)

Q = torch.randn(B, N, D).mul(2).round().clamp(-128, 127)
K = torch.randn(B, N, D).mul(2).round().clamp(-128, 127)
V = torch.randn(B, N, D).mul(32).round().clamp(-128, 127)

Qi, Ki, Vi = (M[0].numpy().astype(np.int64) for M in (Q, K, V))
write_mem_files(Qi, Ki, Vi)

expected = fixed_point_attention(Qi, Ki, Vi)
np.savetxt("expected_o.csv", expected, fmt="%d", delimiter=",")
error = np.abs(expected - attention(Q[0].double(), K[0].double(), V[0].double()).numpy())

Q, K, V = Q.to(DEVICE), K.to(DEVICE), V.to(DEVICE)

# actual benchmark
if DEVICE == "cuda":
    attention(Q, K, V)
    torch.cuda.synchronize()
    graph = torch.cuda.CUDAGraph()
    with torch.cuda.graph(graph):
        output = attention(Q, K, V)
    run = graph.replay
else:
    run = lambda: attention(Q, K, V)

timer = benchmark.Timer(stmt="run()", globals={"run": run}, num_threads=torch.get_num_threads())
timer.timeit(RUNS) # warmup
result = timer.timeit(RUNS)

# measurements (causal half only)
latency = result.mean
scores = B * N * (N + 1) // 2
matmul_flops = 4 * D * scores
scaling_flops = scores
softmax_flops = 3 * scores
flops = matmul_flops + scaling_flops + softmax_flops

print(f"Device:           {DEVICE}")
print(f"Latency:          {latency * 1e6:.2f} us")
print(f"Token throughput: {B * N / latency:,.2f} tokens/s")
print(f"FLOPs:            {flops:,}")
print(f"Compute:          {flops / latency / 1e9:.2f} GFLOP/s")
print(f"FPGA max error:   {error.max():.3f}")
print(f"FPGA mean error:  {error.mean():.3f}")
print(f"FPGA within +-1:  {100 * np.mean(error <= 1):.2f}%")