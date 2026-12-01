import math

DEPTH = 64
FRACTIONAL_BITS = 16
SCORE_FRACTIONAL_BITS = 3

scale = 2 ** FRACTIONAL_BITS
step = 2 ** SCORE_FRACTIONAL_BITS
score_gap = 0

while True:
    value = int(scale * math.exp(-score_gap / (step * math.sqrt(DEPTH))))
    if value == 0:
        break

    print(f"{score_gap}: {value}")
    score_gap += 1

print("default: 0")