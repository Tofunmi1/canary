"""Property check of the capital-coupled evidence rule (research prototype). usage: python3 -I floorcheck.py
Rule: at epoch t a predictable execution fraction c_t in [0,1] (the stress cap / allocation limit, chosen before the epoch) sets the exposure q_t = c_t * w0 * W_{t-1}.
Evidence is credited only for the executed fraction, on the score clipped below at -b:  W_t = min(M, W_{t-1} * (1 + kappa * c_t * max(x_t, -b))), kappa = 1/b  (so the factor is >= 0 with no floor needed).
Claims checked:
  (1) scored P&L  sum q_t x_t  >=  -w0/kappa - sum q_t * max(0, -x_t - b)        (floor plus the overshoot beyond the clip; exactly -w0/kappa when no epoch loses more than b)
  (2) under a mean-zero (or negative) score with c_t arbitrary predictable, P(W ever >= M) <= 1/M
  (3) the uncoupled rule (credit the full epoch, expose only c_t of w0 W) breaks the floor, as in the two-epoch example"""
import numpy as np
rng = np.random.default_rng(5)
b = 0.005; kap = 1 / b; w0 = 0.01; M = 50.0

def run(x, c, coupled=True, clip=True):
    W = 1.0; pnl = 0.0; over = 0.0; mx = 1.0
    for xt, ct in zip(x, c):
        q = ct * w0 * W; pnl += q * xt; over += q * max(0.0, -xt - b)
        xe = max(xt, -b) if clip else xt
        W = min(M, W * max(0.0, 1 + kap * (ct if coupled else 1.0) * xe)); mx = max(mx, W)
    return pnl, over, mx

# (1) random paths: heavy tails, random caps
worst = 1e9; viol = 0
for _ in range(20000):
    n = rng.integers(2, 120); x = rng.standard_t(2.2, n) * 0.003 + rng.normal(0, 0.001, n); c = rng.choice([0, 0.05, 0.1, 0.5, 1.0], n)
    pnl, over, _m = run(x, c)
    slack = pnl - (-w0 / kap - over); worst = min(worst, slack); viol += slack < -1e-15
print(f"(1) coupled rule, 20000 heavy-tailed paths with random caps: floor violated in {viol} paths; smallest slack {worst:.3e}")
# no-overshoot case: floor is exactly -w0/kappa
viol = 0; low = 0
for _ in range(20000):
    n = rng.integers(2, 120); x = np.clip(rng.normal(0, 0.003, n), -b, None); c = rng.choice([0, 0.1, 0.5, 1.0], n)
    pnl, _o, _m = run(x, c); low = min(low, pnl); viol += pnl < -w0 / kap - 1e-15
print(f"    paths with every epoch loss <= b: violated in {viol}; worst scored P&L {low:.3e} vs floor {-w0 / kap:.3e}")
# (3) the two-epoch example from the review: +0.5% then -0.5%, w0 = 1%, kappa = 200
for coupled in (False, True):
    pnl, over, _ = run([0.005, -0.005], [0.1, 1.0], coupled=coupled)      # invest 10% of the allowance after the gain epoch, the full allowance after the loss epoch
    print(f"(3) two-epoch example, {'coupled' if coupled else 'uncoupled'}: scored P&L {pnl * 1e4:+.3f} bp (floor {-w0 / kap * 1e4:+.3f} bp)")
# (2) false crossings under a mean-zero null with a clip-valid score and arbitrary predictable caps
cross = 0; N = 40000
for _ in range(N):
    n = 181; x = np.clip(rng.standard_t(3, n) * 0.002, -b, None); x = x - x.mean() * 0       # clipped, then re-centred below
    x = np.clip(rng.standard_t(3, n) * 0.002, -b, None); x -= max(0.0, x.mean())            # mean <= 0 after clipping
    c = rng.choice([0.2, 0.6, 1.0], n)
    cross += run(x, c)[2] >= M * 0.999
print(f"(2) mean<=0 clipped null, {N} paths of 181 epochs, caps arbitrary: P(W reaches M={M:g}) = {cross / N:.5f}  (bound 1/M = {1 / M:.3f})")
