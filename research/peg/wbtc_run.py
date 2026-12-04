"""Second peg pool: WBTC/cbBTC 1bp. Does the static band win on a non-stable peg?

Rules are PLAN.md, unchanged. Rule 4 applies first: static +-5bp and +-10bp must both be positive in both halves, or
the pool has no band edge and nothing else about it counts. But a bitcoin-wrapper pair is not a stable: its price
ranged 0.997 to 1.057 over the window, so the rule's fixed 5/10bp widths may simply be too tight to be informative.
The wider grid is reported alongside, and the baseline verdict is given against the rule as written.

usage: python3 -I wbtc_run.py [exact.json]
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "wbtccbbtc", "exact_cbbtc.json")
sys.argv = ["pegmodel", DATA, "100"]

import numpy as np
import pegmodel as P
from pegmodel import feeval, close, pre, sp, DAYS, BARS_DAY

bp = 1e-4
GRID = [1, 2, 3, 5, 7, 10, 15, 20, 30, 50, 75, 100, 150, 200, 300, 500]


def main():
    print(f"days {DAYS}, bars {P.NBU}")
    tot = float(feeval.sum()) / 1e6
    print(f"total pool fee revenue: ${tot:,.0f} over {DAYS} days -> ${tot*365/DAYS:,.0f}/yr")

    s = close
    s0 = s[0]
    x = (s * s / (s0 * s0) - 1) * 1e4
    print(f"open price {s0**2:.6f}; price relative to open: p1 {np.percentile(x,1):+.1f}bp "
          f"p50 {np.percentile(x,50):+.1f}bp p99 {np.percentile(x,99):+.1f}bp")

    print(f"\n{'width':>8s} {'excess':>8s} {'1st':>8s} {'2nd':>8s} {'t':>6s} {'fees':>8s} {'diverge':>8s}")
    rows = {}
    for w in GRID:
        e, e1, e2, t, fee, div = P.judge([(1.0, w * bp)])
        rows[w] = (e, e1, e2, t)
        print(f"{w:6d}bp {e:8.2f} {e1:8.2f} {e2:8.2f} {t:6.2f} {fee:8.2f} {div:8.2f}")

    # rule 4, as written
    ok5 = rows[5][1] > 0 and rows[5][2] > 0
    ok10 = rows[10][1] > 0 and rows[10][2] > 0
    print(f"\nRULE 4 baseline (+-5bp both halves: {ok5}, +-10bp both halves: {ok10})")
    if not (ok5 and ok10):
        print("  -> baseline fails; by the rule as written this pool has no band edge and nothing else counts.")
        print("     The wider grid above is reported for information only.")

    win = [w for w in GRID if rows[w][0] > 0 and rows[w][1] > 0 and rows[w][2] > 0 and rows[w][3] >= 2]
    print(f"\nwidths meeting the full winner rule (excess>0 whole + both halves, t>=2): {win or 'none'}")

    # ceiling: how much of the pool's fee stream can a band take here
    s0 = close[0]
    for w in (15, 50, 150):
        sa, sb = P.band(s0, w * bp)
        lo = np.maximum(np.minimum(pre, sp), sa)
        hi = np.minimum(np.maximum(pre, sp), sb)
        ins = float(feeval[hi > lo].sum())
        print(f"  share of fee revenue inside +-{w}bp of the open: {100*ins/feeval.sum():.1f}%")


if __name__ == "__main__":
    main()
