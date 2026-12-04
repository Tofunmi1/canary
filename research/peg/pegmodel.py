"""The replay model, with the fee share computed correctly for a multi-leg sleeve.

`real_replay.fees_range` gives a band the share L/(L_act + L), where L_act is the POOL's liquidity. It ignores the
other legs of the same sleeve. Legs sharing a centre are nested, so a narrow leg sits wholly inside a wide one, and
two bands can double-count the same fee volume.

A leg's share is also not L_i/(L_act + L_i) when another leg is active: at any price inside both, both are in the
pool's active liquidity, and the fee splits by L across all of them. So the honest quantity is the sleeve's total
share, computed per piece of the price path:

    fee = sum over swaps, over pieces of that swap's path, of
              swap_fee * (piece_path / swap_path) * (L_own(piece) / (L_pool + L_own(piece)))

where L_own(piece) is the sleeve's liquidity active at that piece (all legs whose range contains it). With one leg
this reduces exactly to fees_range, which is checked in run_corrected.py.
"""
import math
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab", "real"))

import numpy as np
from real_replay import close, starts, fees_full, val, pre, sp, feeval, Lact, NBU, BARS_DAY, DAYS

CAP = 1e6 * 1e6          # $1M in raw token1 units
GAS = 5.0e6


def band(s0, wlo, whi=None):
    """half-widths in price space: the range is [s0/sqrt(1+wlo), s0*sqrt(1+whi)]"""
    if whi is None:
        whi = wlo
    return math.sqrt(s0 * s0 / (1 + wlo)), math.sqrt(s0 * s0 * (1 + whi))


def make(W, s, sa, sb):
    sc = min(max(s, sa), sb)
    return (W / ((sc - sa) + (1 / sc - 1 / sb) * s * s), sa, sb)


def _plen(a, b):
    """length of the path from a to b in the metric fees_range uses is direction dependent; callers pass ordered"""
    return b - a


def sleeve(parts, s0):
    legs = []
    for p in parts:
        if len(p) == 2:
            wt, wlo = p
            whi = wlo
        else:
            wt, wlo, whi = p
        sa, sb = band(s0, wlo, whi)
        legs.append(make(CAP * wt, s0, sa, sb))
    return legs


def fees_sleeve(legs, b0, nb):
    """per-bar fees for the whole sleeve, with every leg's share resolved against the others"""
    out = np.zeros(nb, dtype=float)
    if not legs:
        return out
    bounds = sorted({sa for (_, sa, _) in legs} | {sb for (_, _, sb) in legs})
    Ls = np.array([L for (L, _, _) in legs])
    sas = np.array([sa for (_, sa, _) in legs])
    sbs = np.array([sb for (_, _, sb) in legs])

    for k in range(nb):
        b = b0 + k
        i0, i1 = starts[b], starts[b + 1]
        if i1 <= i0:
            continue
        p0 = pre[i0:i1]
        p1 = sp[i0:i1]
        fv = feeval[i0:i1]
        Lp = Lact[i0:i1]
        dn = p1 < p0
        lo = np.minimum(p0, p1)
        hi = np.maximum(p0, p1)
        ok = hi > lo
        if not ok.any():
            continue
        # total path length per swap, in the metric that makes fees additive
        tot = np.where(dn, 1.0 / np.maximum(p1, 1e-30) - 1.0 / np.maximum(p0, 1e-30), p1 - p0)
        tot = np.abs(tot)
        tot = np.where(tot > 0, tot, 1.0)

        fbar = 0.0
        for a, c in zip(bounds[:-1], bounds[1:]):
            # this piece [a, c] is active for swaps whose path crosses it
            if c <= a:
                continue
            act = (sas <= a + 1e-18) & (sbs >= c - 1e-18)
            Lown = float(Ls[act].sum())
            if Lown <= 0:
                continue
            # path length of this piece inside each swap, in the same metric
            plo = np.maximum(lo, a)
            phi = np.minimum(hi, c)
            inside = phi > plo
            if not inside.any():
                continue
            piece = np.where(dn, 1.0 / np.maximum(phi, 1e-30) - 1.0 / np.maximum(plo, 1e-30), phi - plo)
            piece = np.abs(np.where(inside, piece, 0.0))
            fbar += float((fv * (piece / tot) * (Lown / (Lp + Lown))).sum())
        out[k] = fbar
    return out


def nav(parts, b0=0, nb=None):
    nb = (NBU - b0) if nb is None else nb
    s0 = close[b0]
    legs = sleeve(parts, s0)
    fees = np.cumsum(fees_sleeve(legs, b0, nb))
    hold = np.empty(nb)
    for k in range(nb):
        s = close[b0 + k]
        hold[k] = sum(val(L, sa, sb, s)[0] for (L, sa, sb) in legs)
    return hold + fees, float(fees[-1])


def twin(b0=0, nb=None):
    nb = (NBU - b0) if nb is None else nb
    L = CAP / (2 * close[b0])
    fees = 0.0
    arr = np.zeros(nb)
    for j in range(nb):
        b = b0 + j
        fees += fees_full(starts[b], starts[b + 1], L)
        arr[j] = 2 * L * close[b] + fees
    return arr


def apr(a, days):
    return ((a[-1] / a[0]) ** (365.0 / days) - 1.0) * 100.0


def tstat(a, tw):
    r = np.diff(np.r_[CAP, a]) / np.r_[CAP, a[:-1]]
    q = np.diff(np.r_[CAP, tw]) / np.r_[CAP, tw[:-1]]
    n = min(len(r), len(q)) // BARS_DAY
    if n < 2:
        return 0.0
    d = np.array([(1 + r[k * BARS_DAY:(k + 1) * BARS_DAY]).prod()
                  - (1 + q[k * BARS_DAY:(k + 1) * BARS_DAY]).prod() for k in range(n)])
    sd = d.std(ddof=1)
    return float(d.mean() / (sd / math.sqrt(n))) if sd > 0 else 0.0


HALF = NBU // 2


def judge(parts, half=None):
    half = HALF if half is None else half
    d = DAYS
    tw = twin()
    a, fees = nav(parts)
    a1, _ = nav(parts, 0, half)
    a2, _ = nav(parts, half, NBU - half)
    tw1, tw2 = twin(0, half), twin(half, NBU - half)
    e = apr(a, d) - apr(tw, d)
    e1 = apr(a1, d / 2) - apr(tw1, d / 2)
    e2 = apr(a2, d / 2) - apr(tw2, d / 2)
    hold_end = a[-1] - fees
    div = (hold_end / CAP - 1) * (365 / d) * 100
    return e, e1, e2, tstat(a, tw), (fees / CAP) * (365 / d) * 100, div


if __name__ == "__main__":
    import sys
    bp = 1e-4
    print(f"days {DAYS}")
    print(f"{'shape':34s} {'all':>7s} {'1st':>7s} {'2nd':>7s} {'t':>6s} {'fees':>7s} {'div':>7s}")
    for name, parts in [
        ("single +-5bp", [(1.0, 5 * bp)]),
        ("single +-10bp", [(1.0, 10 * bp)]),
        ("single +-15bp", [(1.0, 15 * bp)]),
        ("ladder 50/30/20 0.5/1/5x of 15bp", [(0.5, 7.5 * bp), (0.3, 15 * bp), (0.2, 75 * bp)]),
        ("ladder 34/33/33 0.5/1/5x of 15bp", [(1 / 3, 7.5 * bp), (1 / 3, 15 * bp), (1 / 3, 75 * bp)]),
    ]:
        e, e1, e2, t, fee, div = judge(parts)
        print(f"{name:34s} {e:7.2f} {e1:7.2f} {e2:7.2f} {t:6.2f} {fee:7.2f} {div:7.2f}")
