# Independent reference (Python Decimal, 100 digits) for CanaryMath. Inputs are the exact Q96 integers handed to Solidity.
import random
from decimal import Decimal, getcontext
getcontext().prec = 100
Q96 = Decimal(2) ** 96
def sqrt_x96(tick):  # sqrt(1.0001^tick) * 2^96, floor
    return int((Decimal("1.0001").sqrt() ** tick) * Q96)
def clip(x, a, b): return max(a, min(b, x))
def hold(L, sa, sb, sr):
    s = clip(sr, sa, sb); x = L * (1 / s - 1 / sb); y = L * (s - sa); return x, y
def value(L, sa, sb, sr):
    x, y = hold(L, sa, sb, sr); return x * sr * sr + y
rng = random.Random(2026)
with open("vectors/vr.csv", "w") as f:
    for _ in range(300):
        L = int(10 ** rng.uniform(6, 24)); lo = rng.randrange(-150000, 150000, 10); hi = lo + rng.randrange(20, 60000, 10)
        tr = rng.randrange(lo - 20000, hi + 20000)
        SA, SB, SR = sqrt_x96(lo), sqrt_x96(hi), sqrt_x96(tr)
        sa, sb, sr = Decimal(SA) / Q96, Decimal(SB) / Q96, Decimal(SR) / Q96
        x, y = hold(L, sa, sb, sr); v = value(L, sa, sb, sr)
        f.write(f"{L},{SA},{SB},{SR},{int(x)},{int(y)},{int(v)}\n")
with open("vectors/leak.csv", "w") as f:   # mint at distorted spot S, claim valued at oracle R: leak = (cost at S valued at R - V_R) / V_R
    for _ in range(300):
        L = int(10 ** rng.uniform(8, 24)); lo = rng.randrange(-30000, 30000, 10); hi = lo + rng.randrange(100, 20000, 10)
        tr = rng.randrange(lo - 3000, hi + 3000); ts = tr + rng.randrange(-1500, 1500)
        SA, SB, SR, SS = sqrt_x96(lo), sqrt_x96(hi), sqrt_x96(tr), sqrt_x96(ts)
        sa, sb, sr, ss = [Decimal(z) / Q96 for z in (SA, SB, SR, SS)]
        xs, ys = hold(L, sa, sb, ss); cost = xs * sr * sr + ys; v = value(L, sa, sb, sr)
        leak = (cost - v) / v if v > 0 else Decimal(0)
        f.write(f"{L},{SA},{SB},{SR},{SS},{int(leak * Decimal(10) ** 18)}\n")
print("vectors written")
