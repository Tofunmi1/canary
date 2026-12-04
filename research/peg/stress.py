"""Is the ladder dominated? It earns the same fees as a single band (see pegmodel), so the only question left is the
tail: what does a one-block depeg cost it, against the single band of the same yield?

A ladder that earns the same and loses more in a depeg is strictly worse, and the honest answer is not to ship it.

usage: python3 -I stress.py [exact.json] [lpfee]
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "stable-v2", "data", "exact.json")
LPFEE = sys.argv[2] if len(sys.argv) > 2 else "100"
sys.argv = ["pegmodel", DATA, LPFEE]

import pegmodel as P
from pegmodel import close, val, CAP

bp = 1e-4


def stress(parts, drop, s0=None):
    """value after a one-block move of `drop` (fraction, negative = down), as a share of value at the open"""
    s0 = close[0] if s0 is None else s0
    legs = P.sleeve(parts, s0)
    v0 = sum(val(L, sa, sb, s0)[0] for (L, sa, sb) in legs)
    after = s0 * (1.0 + drop)
    v1 = sum(val(L, sa, sb, after)[0] for (L, sa, sb) in legs)
    return (v1 / v0 - 1.0) * 100.0


def main():
    s0 = close[0]
    print(f"open price {s0**2:.6f} (token1 per token0)")
    print(f"\n{'shape':34s} {'excess':>7s} {'t':>5s} {'-2%':>7s} {'-5%':>7s} {'-10%':>8s} {'+5%':>7s}")
    u = 15 * bp
    rows = [
        ("single +-5bp", [(1.0, 5 * bp)]),
        ("single +-10bp", [(1.0, 10 * bp)]),
        ("single +-15bp", [(1.0, 15 * bp)]),
        ("single +-20bp", [(1.0, 20 * bp)]),
        ("single +-30bp", [(1.0, 30 * bp)]),
        ("ladder 50/30/20 at 0.5/1/5x", [(0.5, 0.5 * u), (0.3, u), (0.2, 5 * u)]),
        ("ladder 34/33/33 at 0.5/1/5x", [(1 / 3, 0.5 * u), (1 / 3, u), (1 / 3, 5 * u)]),
        ("ladder 40/40/20 at 0.5/1/5x", [(0.4, 0.5 * u), (0.4, u), (0.2, 5 * u)]),
    ]
    for name, parts in rows:
        e, _, _, t, _, _ = P.judge(parts)
        print(f"{name:34s} {e:7.2f} {t:5.1f} {stress(parts,-0.02):7.2f} {stress(parts,-0.05):7.2f} "
              f"{stress(parts,-0.10):8.2f} {stress(parts,0.05):7.2f}")


if __name__ == "__main__":
    main()
