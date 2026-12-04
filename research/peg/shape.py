"""Is the band shape derived or fitted?

Decomposes excess over the full-range twin into its two parts, per width:
  fees      what the band collected (concentration times fee volume)
  divergence  what its value did against the twin, with fees taken out (short gamma)
Then asks whether the ladder's hand-picked 50/30/20 is what the two curves imply, or a lucky guess.

usage: python3 -I shape.py swaps_exact.json LPFEE_PIPS
"""
import os, sys, math
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab", "real"))
import numpy as np
from real_replay import close, starts, fees_range, fees_full, val, NBU, BARS_DAY, DAYS

CAP = float(os.environ.get("CAPUSD", 1e6)) * 1e6
GAS = 5.0 * 1e6
COST = 0.1e-4
HALF = NBU // 2


def band(s0, w):
    return math.sqrt(s0 * s0 / (1 + w)), math.sqrt(s0 * s0 * (1 + w))


def _make(W, s, sa, sb):
    sc = min(max(s, sa), sb)
    per = (sc - sa) + (1 / sc - 1 / sb) * s * s
    return (W / per, sa, sb)


def run(parts, b0=0, nb=None):
    """parts = (weight, half width fraction). static: placed at the open, never moved.
    returns nav, total fees, inside-bar share"""
    nb = (NBU - b0) if nb is None else nb
    s0 = close[b0]
    pos = [_make(CAP * wt, s0, *band(s0, w)) for wt, w in parts]
    fees = 0.0
    nav = np.zeros(nb)
    inside = 0
    for j in range(nb):
        b = b0 + j
        s = close[b]
        for (L, sa, sb) in pos:
            fees += fees_range(starts[b], starts[b + 1], L, sa, sb)
            if sa <= s <= sb:
                inside += 1
        nav[j] = fees + sum(val(L, sa, sb, s)[0] for (L, sa, sb) in pos)
    return nav, fees, inside / (nb * len(pos))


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
    """t on daily excess: each day's return over the twin's, same day"""
    r = np.diff(np.r_[CAP, nav]) / np.r_[CAP, nav[:-1]]
    q = np.diff(np.r_[CAP, tw]) / np.r_[CAP, tw[:-1]]
    n = min(len(r), len(q)) // BARS_DAY
    d = np.array([(1 + r[k * BARS_DAY:(k + 1) * BARS_DAY]).prod() - (1 + q[k * BARS_DAY:(k + 1) * BARS_DAY]).prod()
                  for k in range(n)])
    sd = d.std(ddof=1)
    return (d.mean() / (sd / math.sqrt(n)) if sd > 0 else 0.0), d


def decompose(parts, b0=0, nb=None):
    """excess in points a year, split into the fee part and the value (divergence) part"""
    nb = (NBU - b0) if nb is None else nb
    d = nb / BARS_DAY
    nav, fees, inside = run(parts, b0, nb)
    tw = twin(b0, nb)
    # fee part: what the band earned in fees, annualised
    feepts = apr(np.r_[CAP, np.full(nb, fees)], d) if False else (fees / CAP) * (365 / d) * 100
    twfees = (tw[-1] - 2 * (CAP / (2 * close[b0])) * close[b0]) if False else 0.0
    # value part: final value without fees, against the twin without fees
    valband = nav[-1] - fees
    valtwin = 2 * (CAP / (2 * close[b0])) * close[b0]
    divpts = ((valband / CAP) - (valtwin / CAP)) * (365 / d) * 100
    exc = apr(nav, d) - apr(tw, d)
    return exc, feepts, divpts, inside, fees, nav, tw


def main():
    tw = twin()
    tw1, tw2 = twin(0, HALF), twin(HALF, NBU - HALF)
    d = DAYS
    bp = 1e-4
    print(f"days {d}; twin APR {apr(np.r_[CAP, tw], d):.3f}%")
    grid = [1, 2, 3, 4, 5, 7, 10, 15, 20, 30, 50, 100]
    print(f"\n{'half width':>11s} {'excess':>8s} {'fees':>8s} {'diverge':>8s} {'inside':>7s} {'t':>6s} "
          f"{'1st half':>9s} {'2nd half':>9s}")
    best = None
    for w in grid:
        exc, fee, div, inside, _, nav, _ = decompose([(1.0, w * bp)])
        t, _ = tstat(nav, tw)
        n1, _, _ = run([(1.0, w * bp)], 0, HALF)
        n2, _, _ = run([(1.0, w * bp)], HALF, NBU - HALF)
        e1 = apr(n1, d / 2) - apr(tw1, d / 2)
        e2 = apr(n2, d / 2) - apr(tw2, d / 2)
        print(f"{w:8d} bp {exc:8.2f} {fee:8.2f} {div:8.2f} {inside*100:6.0f}% {t:6.1f} {e1:9.2f} {e2:9.2f}")
        if best is None or exc > best[1]:
            best = (w, exc)
    print(f"\nbest single width: {best[0]} bp, {best[1]:.2f} pts")

    print("\n--- shapes, at the best single width as the unit ---")
    u = best[0] * bp
    rows = [
        ("single band (the best one)", [(1.0, u)]),
        ("ladder 50/30/20 at 0.5x/1x/5x", [(0.5, 0.5 * u), (0.3, u), (0.2, 5 * u)]),
        ("ladder 50/30/20 at 1x/2x/10x", [(0.5, u), (0.3, 2 * u), (0.2, 10 * u)]),
        ("ladder 34/33/33", [(1 / 3, 0.5 * u), (1 / 3, u), (1 / 3, 5 * u)]),
        ("ladder 40/40/20", [(0.4, 0.5 * u), (0.4, u), (0.2, 5 * u)]),
        ("two bands 70/30 at 1x/5x", [(0.7, u), (0.3, 5 * u)]),
    ]
    print(f"{'shape':32s} {'excess':>8s} {'fees':>8s} {'diverge':>8s} {'1st':>7s} {'2nd':>7s} {'t':>6s}")
    for name, parts in rows:
        exc, fee, div, inside, _, nav, _ = decompose(parts)
        t, _ = tstat(nav, tw)
        n1, _, _ = run(parts, 0, HALF)
        n2, _, _ = run(parts, HALF, NBU - HALF)
        e1 = apr(n1, d / 2) - apr(tw1, d / 2)
        e2 = apr(n2, d / 2) - apr(tw2, d / 2)
        print(f"{name:32s} {exc:8.2f} {fee:8.2f} {div:8.2f} {e1:7.2f} {e2:7.2f} {t:6.1f}")


if __name__ == "__main__":
    main()
