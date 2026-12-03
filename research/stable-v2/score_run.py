"""StableLadder (and the single bands) through Canary's score, on the real recorded 1 bp USDC/USDT swaps.
usage: python3 score_run.py data/exact.json 100
The score is the contract's: per period x = min(h - h_full, max(h, 0)), h = return with the price move taken out
(Score.hedged), record W' = min(50, W * (1 + c*max(x,-b)/b)), b = 0.5%. Periods are 6 hours, as in the evidence runs.
This is an offline copy of the formula, not the contract: the contract's own score was checked against it on the ETH days."""
import os, sys, math
import numpy as np
from variants import *  # noqa: F401,F403  (loads the swaps from argv)
from variants import _make

PERIOD = 72  # bars of 5 minutes = 6 hours
B, CAPW = 0.005, 50.0


def epochs(plan_parts, c):
    s0 = close[0]
    pos = []
    for wt, w in plan_parts:
        sa, sb = band(s0, w)
        pos.append(_make(CAP * wt, s0, sa, sb))
    Lt = CAP / (2 * s0)
    W, rows = 1.0, []
    n = NBU // PERIOD
    for e in range(n):
        b0, b1 = e * PERIOD, (e + 1) * PERIOD
        sS, sE = close[b0], close[b1 - 1]
        vS = sum(val(L, sa, sb, sS)[0] for L, sa, sb in pos)
        eS = sum(val(L, sa, sb, sS)[1] for L, sa, sb in pos)
        fee = sum(fees_range(starts[b0], starts[b1], L, sa, sb) for L, sa, sb in pos)
        vE = sum(val(L, sa, sb, sE)[0] for L, sa, sb in pos) + fee
        ratio = (sE / sS) ** 2
        h = vE / vS - 1 - (eS / vS) * (ratio - 1)
        tS = 2 * Lt * sS
        tfee = fees_full(starts[b0], starts[b1], Lt)
        tE = 2 * Lt * sE + tfee
        hf = tE / tS - 1 - 0.5 * (ratio - 1)
        x = min(h - hf, max(h, 0.0))
        W = min(CAPW, W * (1 + c * max(x, -B) / B))
        rows.append((x, W))
    return rows


if __name__ == "__main__":
    bp = 1e-4
    cases = [("static +-10bp", [(1.0, 10 * bp)]), ("static +-5bp", [(1.0, 5 * bp)]),
             ("LADDER 50/30/20 +-3/10/50", [(0.5, 3 * bp), (0.3, 10 * bp), (0.2, 50 * bp)])]
    print(f"{DAYS} days, {NBU // PERIOD} six hour periods")
    print(f"{'strategy':28s} {'c':>5s} {'final record':>13s} {'limit at w0=1%':>15s} {'periods x>0':>12s} {'worst x':>9s}")
    for name, parts in cases:
        for c in (1.0, 0.25):
            rows = epochs(parts, c)
            xs = np.array([r[0] for r in rows])
            W = rows[-1][1]
            print(f"{name:28s} {c:5.2f} {W:13.3f} {W * 1:14.2f}% {np.mean(xs > 0) * 100:11.0f}% {xs.min() * 100:8.4f}%")
