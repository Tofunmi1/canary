"""Could the fee bug have HIDDEN a winner? The one class it biased against.

`fees_range` is exact for one leg, and exact for legs in ranges that do not overlap (no leg covers another, so the
dilution term is zero). It was wrong only when legs nested. So the bug did not make a single-leg winner look like a
loser; it made NESTED multi-leg positions look better than DISJOINT ones. Any search that used it was steered toward
nesting and away from placing capital in separate, non-overlapping ranges.

That is the one place a winner could still be hiding, so it is tested here with the corrected model. A disjoint pair
puts concentrated liquidity at two levels and nothing in between; a single band spanning both pays a thinner rate
everywhere but earns in transit. Which wins is an empirical question, and it has never been asked cleanly.

usage: python3 -I disjoint.py [exact.json]
"""
import os, sys, math

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "stable-v2", "data", "exact.json")
sys.argv = ["pegmodel", DATA, "100"]

import numpy as np
import pegmodel as P
from pegmodel import close, CAP, NBU, DAYS

bp = 1e-4


def legs_from(bounds, s0=None):
    """bounds = [(weight, lo_bp, hi_bp)] relative to the centre; returns legs for fees_sleeve/val"""
    s0 = close[0] if s0 is None else s0
    out = []
    for wt, lo, hi in bounds:
        sa = s0 * math.sqrt(1.0 + lo * bp)
        sb = s0 * math.sqrt(1.0 + hi * bp)
        sc = min(max(s0, sa), sb)
        per = (sc - sa) + (1 / sc - 1 / sb) * s0 * s0
        out.append((CAP * wt / per, sa, sb))
    return out


def judge(bounds):
    legs = legs_from(bounds)
    nb = NBU
    fees = np.cumsum(P.fees_sleeve(legs, 0, nb))
    hold = np.empty(nb)
    for k in range(nb):
        s = close[k]
        hold[k] = sum(P.val(L, sa, sb, s)[0] for (L, sa, sb) in legs)
    nav = hold + fees

    def seg(b0, n):
        # a sleeve opened at the start of its own segment: centred on the price at b0, not on the window open
        lg = legs_from(bounds, close[b0])
        f = np.cumsum(P.fees_sleeve(lg, b0, n))
        h = np.empty(n)
        for k in range(n):
            s = close[b0 + k]
            h[k] = sum(P.val(L, sa, sb, s)[0] for (L, sa, sb) in lg)
        return h + f

    d = DAYS
    half = NBU // 2
    tw, tw1, tw2 = P.twin(), P.twin(0, half), P.twin(half, NBU - half)
    a1, a2 = seg(0, half), seg(half, NBU - half)
    e = P.apr(nav, d) - P.apr(tw, d)
    e1 = P.apr(a1, d / 2) - P.apr(tw1, d / 2)
    e2 = P.apr(a2, d / 2) - P.apr(tw2, d / 2)
    return e, e1, e2, P.tstat(nav, tw)


def main():
    print(f"days {DAYS}, open {close[0]**2:.6f}")
    print(f"\n{'shape':46s} {'all':>7s} {'1st':>7s} {'2nd':>7s} {'t':>6s}")

    rows = [
        ("single +-15bp (the incumbent)", [(1.0, -15, 15)]),
        ("single +-30bp", [(1.0, -30, 30)]),
        ("single +-60bp", [(1.0, -60, 60)]),
        ("disjoint pair, 50/50, [-20,-8] [8,20]", [(0.5, -20, -8), (0.5, 8, 20)]),
        ("disjoint pair, 50/50, [-40,-10] [10,40]", [(0.5, -40, -10), (0.5, 10, 40)]),
        ("disjoint pair, 70/30, [-15,-5] [10,40]", [(0.7, -15, -5), (0.3, 10, 40)]),
        ("adjacent halves, [-30,0] [0,30]", [(0.5, -30, 0), (0.5, 0, 30)]),
        ("one-sided below, [-40,-5]", [(1.0, -40, -5)]),
        ("one-sided above, [5,40]", [(1.0, 5, 40)]),
        ("three disjoint, [-30,-20] [-5,5] [20,30]",
         [(1 / 3, -30, -20), (1 / 3, -5, 5), (1 / 3, 20, 30)]),
        ("butterfly 30/40/30, [-60,-20] [-10,10] [20,60]",
         [(0.3, -60, -20), (0.4, -10, 10), (0.3, 20, 60)]),
    ]
    for name, b in rows:
        e, e1, e2, t = judge(b)
        print(f"{name:46s} {e:7.2f} {e1:7.2f} {e2:7.2f} {t:6.2f}")

    # where did the price actually go? a one-sided band only wins if the price stays on its side
    s = close
    x = (s * s / (s[0] * s[0]) - 1) * 1e4
    print(f"\nprice vs open: p5 {np.percentile(x,5):+.1f} p50 {np.percentile(x,50):+.1f} "
          f"p95 {np.percentile(x,95):+.1f}; share of time above open {100*(x>0).mean():.0f}%")


if __name__ == "__main__":
    main()
