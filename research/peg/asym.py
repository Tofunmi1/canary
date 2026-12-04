"""Asymmetric static bands: is the price's one-sidedness real, or is it just this window's drift?

Prior: the pool trades at a premium to 1.0 with a right-skewed level distribution, so a band centred on the OPEN may be
mis-shaped. But relative to the open the distribution is left-skewed (the pool opened near a high), which is drift,
not structure. The two stories disagree, so this has to be derived out of sample.

Rule, written before running:
  * Derive the asymmetry ONLY from the first half: wlo = -p5(x), whi = +p95(x), x = (price/open - 1) in bp,
    each floored at 3 bp. That is a band covering 90% of the first half's time.
  * Evaluate it on the second half. It counts as an improvement only if it beats symmetric +-15bp in BOTH halves.
  * Also print the asymmetry chosen using the WHOLE window. The gap between that and the first-half band is how much
    of the gain would be hindsight.

usage: python3 -I asym.py [exact.json] [lpfee]
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "stable-v2", "data", "exact.json")
LPFEE = sys.argv[2] if len(sys.argv) > 2 else "100"
sys.argv = ["pegmodel", DATA, LPFEE]

import numpy as np
import pegmodel as P
from pegmodel import close, NBU, HALF, BARS_DAY

bp = 1e-4


def xs(b0, nb):
    s0 = close[b0]
    s = close[b0:b0 + nb]
    return (s * s / (s0 * s0) - 1) * 1e4


def derive(b0, nb, lo_q=5, hi_q=95, floor_bp=3.0):
    x = xs(b0, nb)
    wlo = max(floor_bp, -float(np.percentile(x, lo_q)))
    whi = max(floor_bp, float(np.percentile(x, hi_q)))
    return wlo, whi


def show(name, parts):
    e, e1, e2, t, fee, div = P.judge(parts)
    print(f"{name:38s} {e:7.2f} {e1:7.2f} {e2:7.2f} {t:6.2f} {fee:7.2f}")


def main():
    print(f"days {P.DAYS}, first half bars {HALF}")
    w1lo, w1hi = derive(0, HALF)
    walo, wahi = derive(0, NBU)
    print(f"\nderived on first half : wlo {w1lo:.2f} bp, whi {w1hi:.2f} bp")
    print(f"derived on whole window: wlo {walo:.2f} bp, whi {wahi:.2f} bp  (hindsight)")

    print(f"\n{'shape':38s} {'all':>7s} {'1st':>7s} {'2nd':>7s} {'t':>6s} {'fees':>7s}")
    show("symmetric +-10bp", [(1.0, 10 * bp)])
    show("symmetric +-15bp", [(1.0, 15 * bp)])
    show("symmetric +-20bp", [(1.0, 20 * bp)])
    show(f"asym {w1lo:.1f} down / {w1hi:.1f} up (1st half)", [(1.0, w1lo * bp, w1hi * bp)])
    show(f"asym {walo:.1f} down / {wahi:.1f} up (hindsight)", [(1.0, walo * bp, wahi * bp)])

    print("\n--- is it a plateau or a knife edge? nearby asymmetric widths, same down side ---")
    for wlo in [8, 10, 12, 15]:
        for whi in [3, 5, 7, 10]:
            e, e1, e2, t, _, _ = P.judge([(1.0, wlo * bp, whi * bp)])
            print(f"  down {wlo:2d} up {whi:2d}: all {e:6.2f}  1st {e1:6.2f}  2nd {e2:6.2f}  t {t:5.2f}")


if __name__ == "__main__":
    main()
