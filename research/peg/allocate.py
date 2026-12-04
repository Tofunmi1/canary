"""Derive the band shape instead of guessing it.

The edge on a pegged pool is fee share (measured: fees +0.54 pts, divergence -0.01 on USDC/USDT). Fee share is
concave in capital, because a band holding L in a segment of depth L_act earns L/(L+L_act) of the fees, so doubling
the money in one width gets less than double. That concavity is what makes a ladder beat a single band, and it fixes
the weights: give each width capital until its marginal fee yield equals every other width's.

So: measure g_w(a) = fee yield per unit capital, for width w and capital share a. Then water-fill.
The test is whether weights derived on the FIRST half beat the hand-picked ladder on the SECOND half.

usage: python3 -I allocate.py swaps_exact.json LPFEE_PIPS
"""
import os, sys, math, json
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab", "real"))
import numpy as np
from real_replay import close, starts, fees_range, fees_full, val, NBU, BARS_DAY, DAYS

CAP = float(os.environ.get("CAPUSD", 1e6)) * 1e6
HALF = NBU // 2
STEP = 0.05
WIDTHS = [1, 2, 3, 5, 7, 10, 15, 20, 30, 50, 75, 100]  # bp


def band(s0, w):
    return math.sqrt(s0 * s0 / (1 + w)), math.sqrt(s0 * s0 * (1 + w))


def _make(W, s, sa, sb):
    sc = min(max(s, sa), sb)
    per = (sc - sa) + (1 / sc - 1 / sb) * s * s
    return (W / per, sa, sb)


def run(parts, b0=0, nb=None):
    nb = (NBU - b0) if nb is None else nb
    s0 = close[b0]
    pos = [_make(CAP * wt, s0, *band(s0, w)) for wt, w in parts]
    fees = 0.0
    nav = np.zeros(nb)
    for j in range(nb):
        b = b0 + j
        s = close[b]
        for (L, sa, sb) in pos:
            fees += fees_range(starts[b], starts[b + 1], L, sa, sb)
        nav[j] = fees + sum(val(L, sa, sb, s)[0] for (L, sa, sb) in pos)
    return nav, fees


def twin(b0=0, nb=None):
    nb = (NBU - b0) if nb is None else nb
    L = CAP / (2 * close[b0])
    fees = 0.0
    nav = np.zeros(nb)
    for j in range(nb):
        b = b0 + j
        fees += fees_full(starts[b], starts[b + 1], L)
        nav[j] = 2 * L * close[b] + fees
    return nav


def apr(nav, days):
    return ((nav[-1] / nav[0]) ** (365 / days) - 1) * 100


def tstat(nav, tw):
    r = np.diff(np.r_[CAP, nav]) / np.r_[CAP, nav[:-1]]
    q = np.diff(np.r_[CAP, tw]) / np.r_[CAP, tw[:-1]]
    n = min(len(r), len(q)) // BARS_DAY
    d = np.array([(1 + r[k * BARS_DAY:(k + 1) * BARS_DAY]).prod() - (1 + q[k * BARS_DAY:(k + 1) * BARS_DAY]).prod()
                  for k in range(n)])
    sd = d.std(ddof=1)
    return (d.mean() / (sd / math.sqrt(n)) if sd > 0 else 0.0)


def halves(parts):
    d = DAYS
    tw = twin()
    nav, _ = run(parts)
    n1, _ = run(parts, 0, HALF)
    n2, _ = run(parts, HALF, NBU - HALF)
    tw1, tw2 = twin(0, HALF), twin(HALF, NBU - HALF)
    return (apr(nav, d) - apr(tw, d), apr(n1, d / 2) - apr(tw1, d / 2),
            apr(n2, d / 2) - apr(tw2, d / 2), tstat(nav, tw))


def yield_curve(b0, nb, width_bp):
    """fee yield in points a year per unit of the sleeve's capital, for capital shares STEP..1"""
    d = nb / BARS_DAY
    out = {}
    for a in np.arange(STEP, 1.0 + 1e-9, STEP):
        _, fees = run([(float(a), width_bp * 1e-4)], b0, nb)
        out[round(float(a), 4)] = (fees / (CAP * a)) * (365 / d) * 100
    return out


def waterfill(curves, step=STEP / 2, total=1.0):
    """greedy: hand each increment to the width with the highest marginal fee yield right now"""
    a = {w: 0.0 for w in curves}
    while sum(a.values()) < total - 1e-9:
        best, bestm = None, -1e9
        for w, g in curves.items():
            lo, hi = a[w], min(total, a[w] + step)
            if hi - lo < 1e-9:
                continue
            f0, f1 = _interp(g, lo), _interp(g, hi)
            m = (f1 * hi - f0 * lo) / (hi - lo) if hi > 0 else 0.0  # marginal fee per unit capital added
            if m > bestm:
                best, bestm = w, m
        if best is None:
            break
        a[best] = round(min(total, a[best] + step), 10)
    return {w: v for w, v in a.items() if v > 1e-9}


def _interp(g, a):
    """fee yield at capital share a, linearly between the measured points; below STEP scale by a/STEP"""
    if a <= 0:
        return 0.0
    ks = sorted(g)
    if a <= ks[0]:
        return g[ks[0]] * (a / ks[0]) if a > 0 else 0.0
    for i in range(1, len(ks)):
        if a <= ks[i]:
            t = (a - ks[i - 1]) / (ks[i] - ks[i - 1])
            return g[ks[i - 1]] + t * (g[ks[i]] - g[ks[i - 1]])
    return g[ks[-1]]


def main():
    print(f"days {DAYS}, CAP ${CAP/1e6:,.0f}")
    print("\nmeasuring fee yield per unit capital (points a year), first half only")
    curves = {}
    for w in WIDTHS:
        curves[w] = yield_curve(0, HALF, w)
    print(f"{'width':>6s} " + " ".join(f"{a:>7.2f}" for a in sorted(curves[WIDTHS[0]])[:6]))
    for w in WIDTHS:
        g = curves[w]
        print(f"{w:4d}bp " + " ".join(f"{g[a]:7.2f}" for a in sorted(g)[:6]))

    weights = waterfill(curves)
    print("\nwater-filled weights, derived on the first half:")
    for w in sorted(weights):
        print(f"   {w:4d} bp  {weights[w]*100:5.1f}%")

    derived = [(wt, w * 1e-4) for w, wt in weights.items()]
    hand = [(1 / 3, 7.5e-4), (1 / 3, 15e-4), (1 / 3, 75e-4)]
    old = [(0.5, 3e-4), (0.3, 10e-4), (0.2, 50e-4)]
    single = [(1.0, 15e-4)]
    print(f"\n{'shape':40s} {'all':>7s} {'1st':>7s} {'2nd':>7s} {'t':>5s}")
    for name, parts in (("water-filled (derived on 1st half)", derived),
                        ("hand 34/33/33 at 0.5x/1x/5x of 15bp", hand),
                        ("old 50/30/20 at 3/10/50bp", old),
                        ("single +-15bp", single)):
        e, e1, e2, t = halves(parts)
        print(f"{name:40s} {e:7.2f} {e1:7.2f} {e2:7.2f} {t:5.1f}")


if __name__ == "__main__":
    main()
