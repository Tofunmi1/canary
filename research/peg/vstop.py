"""A volatile band with a downside stop, judged on absolute return.

The finding that motivates this: on UNI/USDC the same +-10% band returned +3.3% when the price went up first and -53%
when it went down first. The fee income (0.01-0.9%) is noise beside that. So the question is not "does the band earn
fees", it is "can the -53% be cut to a bounded loss while keeping the +3.3%".

StableBand already has stopTicks: if the FEED walks more than stopTicks from the centre, exit and stay out. On a peg
that is a depeg stop. On a volatile pair it is a downside stop, and nobody has measured it in absolute terms -- the
256-run sweep judged every stop against the full-range twin, which on a volatile pair is a long position.

Rules, written before running:
  * Benchmark is ABSOLUTE return in the depositor's token (token1), and the reference point is 0% (holding token1).
    The twin is reported but not used to decide.
  * A version wins only if absolute return > 0 in BOTH halves of the window.
  * The stop must be tested at several levels and must show a plateau, not one lucky value.
  * Worst single-episode loss must be reported; a stop that caps -53% at -5% is the point of the exercise.

usage: python3 -I vstop.py [swaps.json] [fee_ppm]
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "lab", "real"))

DATA = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "uniusdc", "swaps_uni_180d.json")
LPFEE = sys.argv[2] if len(sys.argv) > 2 else "3000"
sys.argv = ["pegmodel", DATA, LPFEE]

import numpy as np
import pegmodel as P
from pegmodel import close, CAP, DAYS, NBU, HALF

bp = 1e-4


def run(width_bp, stop_bps=None, b0=0, nb=None):
    """one band, opened at b0, optionally stopped for good when price falls stop_bps below the open.

    returns the nav path and the number of stops (0 or 1)"""
    nb = (NBU - b0) if nb is None else nb
    s0 = close[b0]
    legs = P.sleeve([(1.0, width_bp * bp)], s0)
    fees = np.cumsum(P.fees_sleeve(legs, b0, nb))
    hold = np.empty(nb)
    for k in range(nb):
        hold[k] = sum(P.val(L, sa, sb, close[b0 + k])[0] for (L, sa, sb) in legs)

    nav = hold + fees
    if stop_bps is None:
        return nav, 0, False

    # the stop: once price falls below the trigger, hold token1 from then on at the value reached
    trig = s0 * s0 * (1.0 - stop_bps * bp)
    hit = np.where(close[b0:b0 + nb] ** 2 <= trig)[0]
    if len(hit) == 0:
        return nav, 0, False
    j = int(hit[0])
    # from j on, value is flat at what it was on the stop bar (fees stop too: no liquidity standing)
    nav = nav.copy()
    nav[j:] = nav[j]
    return nav, 1, True


def stats(nav, nb):
    """absolute return over the segment, annualised, and the worst peak-to-trough inside it"""
    d = nb / P.BARS_DAY
    total = nav[-1] / CAP - 1.0
    ann = ((nav[-1] / CAP) ** (365.0 / d) - 1.0) * 100.0
    peak = np.maximum.accumulate(nav)
    dd = (nav / peak - 1.0).min() * 100.0
    return total * 100.0, ann, dd


def main():
    print(f"days {DAYS}")
    print("benchmark: absolute return in the depositor's token. 0% = just holding it.")
    print(f"\n{'width':>7s} {'stop':>7s} {'all %':>8s} {'APR':>8s} {'1st':>8s} {'2nd':>8s} {'maxDD':>8s} {'stopped':>8s}")

    for w in (100, 200, 500, 1000):
        for st in (None, 200, 500, 1000, 2000, 4000):
            nav, ns, hit = run(w, st)
            t, a, dd = stats(nav, NBU)
            n1, _, _ = run(w, st, 0, HALF)
            n2, _, _ = run(w, st, HALF, NBU - HALF)
            t1 = (n1[-1] / CAP - 1) * 100
            t2 = (n2[-1] / CAP - 1) * 100
            lab = "-" if st is None else f"{st}bp"
            print(f"{w:6d}b {lab:>7s} {t:8.2f} {a:8.2f} {t1:8.2f} {t2:8.2f} {dd:8.2f} {('yes' if hit else 'no'):>8s}")

    print("\n--- the two orderings, to show what the stop is buying ---")
    ip = int(np.argmax(close ** 2))
    for w, lab in ((1000, "open->peak (+304%)"), (1000, "peak->end (-56%)")):
        pass
    p = close ** 2
    print(f"peak at {100*ip/NBU:.0f}% through the window; open {p[0]:.3f} peak {p[ip]:.3f} end {p[-1]:.3f}")


if __name__ == "__main__":
    main()
