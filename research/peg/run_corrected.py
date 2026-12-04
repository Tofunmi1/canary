"""Corrected numbers: single bands and shapes under the overlap-aware fee model.

The only difference from shape.py is fees_leg's dilution term. Single bands must reproduce shape.py exactly
(dil = 0 for a one-leg sleeve); if they do not, the model port is wrong and nothing else here counts.

usage: python3 -I run_corrected.py [exact.json] [lpfee]
"""
import os, sys, math

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "stable-v2", "data", "exact.json")
LPFEE = sys.argv[2] if len(sys.argv) > 2 else "100"
sys.argv = ["pegmodel", DATA, LPFEE]

import pegmodel as P
from pegmodel import NBU, BARS_DAY, DAYS, HALF

bp = 1e-4


def show(name, parts):
    e, e1, e2, t, fee, div = P.judge(parts)
    print(f"{name:40s} {e:7.2f} {e1:7.2f} {e2:7.2f} {t:6.2f} {fee:7.2f} {div:7.2f}")
    return e


def main():
    print(f"days {DAYS}, bars {NBU}, half {HALF}")
    print(f"\n{'shape':40s} {'all':>7s} {'1st':>7s} {'2nd':>7s} {'t':>6s} {'fees':>7s} {'diverge':>7s}")

    print("\n--- single bands (must match shape.py: 15bp -> 0.52, t 5.7) ---")
    singles = {}
    for w in [1, 2, 3, 4, 5, 7, 10, 15, 20, 30, 50, 100]:
        singles[w] = show(f"single +-{w}bp", [(1.0, w * bp)])

    best = max(singles, key=singles.get)
    print(f"\nbest single width {best} bp at {singles[best]:.2f} pts")

    u = best * bp
    print("\n--- shapes at the best single width as unit ---")
    shapes = [
        ("single (best)", [(1.0, u)]),
        ("old 50/30/20 at 0.5x/1x/5x", [(0.5, 0.5 * u), (0.3, u), (0.2, 5 * u)]),
        ("old 50/30/20 at 1x/2x/10x", [(0.5, u), (0.3, 2 * u), (0.2, 10 * u)]),
        ("34/33/33 at 0.5x/1x/5x", [(1 / 3, 0.5 * u), (1 / 3, u), (1 / 3, 5 * u)]),
        ("40/40/20 at 0.5x/1x/5x", [(0.4, 0.5 * u), (0.4, u), (0.2, 5 * u)]),
        ("two 70/30 at 1x/5x", [(0.7, u), (0.3, 5 * u)]),
    ]
    for name, parts in shapes:
        show(name, parts)


if __name__ == "__main__":
    main()
