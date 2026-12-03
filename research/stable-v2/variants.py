"""Better versions of StableBand, tested on real v4 USDC/USDT swaps (segmentized, exact liquidity).
usage: python3 variants.py swaps_exact.json LPFEE_PIPS
Everything is judged the way the contract judges: money made against a full range twin opened at the same time.
Rules for what counts as better are in PLAN.md and were written before this ran."""
import os, sys, math
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab", "real"))
import numpy as np
import real_replay as RR
from real_replay import close, starts, fees_full, fees_range, val, NBU, BARS_DAY, DAYS

CAP = float(os.environ.get("CAPUSD", 1e6)) * 1e6
GAS = 5.0 * 1e6
COST = 0.1e-4
HALF = NBU // 2


def band(s0, w):
    """a range of price (token1 per token0) +-w around s0; sqrt prices"""
    return math.sqrt(s0 * s0 * (1 - w)), math.sqrt(s0 * s0 * (1 + w))


def liq_for(W, s, sa, sb):
    """liquidity that is worth W at sqrt price s in [sa, sb]"""
    return W / (2 * s - sa - s * s / sb)


def run(plan, b0=0, nb=None):
    """plan(b, s, state) is called each bar. returns the nav array. state is a dict the plan keeps its own things in.
    a plan returns None (do nothing) or a list of (weight, w_lo, w_hi, centre_sqrt) to REPLACE its positions"""
    nb = (NBU - b0) if nb is None else nb
    nav = np.zeros(nb)
    pos = []  # (L, sa, sb)
    cash = CAP
    fees = 0.0
    st = {"b0": b0, "moves": 0}
    for j in range(nb):
        b = b0 + j
        s = close[b]
        for (L, sa, sb) in pos:
            fees += fees_range(starts[b], starts[b + 1], L, sa, sb)
        new = plan(b, s, st, pos)
        if new is not None:
            value = fees + sum(val(L, sa, sb, s)[0] for (L, sa, sb) in pos) + (cash if not pos else 0.0)
            if pos:
                value -= GAS  # one gas charge per change, and a swap cost on what has to be traded
                value -= COST * value * 0.5
            fees = 0.0
            pos = []
            for (wt, sa, sb) in new:
                pos.append(_make(value * wt, s, sa, sb))
            st["moves"] += 1
        nav[j] = fees + sum(val(L, sa, sb, s)[0] for (L, sa, sb) in pos)
    return nav, st["moves"]


def _make(W, s, sa, sb):
    """the (L, sa, sb) holding W at s, if s is inside; if not, all one token and L from that"""
    sc = min(max(s, sa), sb)
    per = (sc - sa) + (1 / sc - 1 / sb) * s * s
    return (W / per, sa, sb)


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


def excess(nav, tw, days):
    """points a year over the twin. both started at CAP"""
    return apr(np.r_[CAP, nav], days) - apr(np.r_[CAP, tw], days)


# ---------------------------------------------------------------------------------------------------------- plans
def static(*parts):
    """parts = (weight, half width as a fraction of price). centred where the run opens"""
    def plan(b, s, st, pos):
        if pos:
            return None
        out = []
        for wt, w in parts:
            sa, sb = band(s, w)
            out.append((wt, sa, sb))
        return out
    return plan


def anchored(w, peg=1.0):
    """centred on the peg, not on where the pool happens to be"""
    def plan(b, s, st, pos):
        if pos:
            return None
        sa, sb = band(peg, w)
        return [(1.0, sa, sb)]
    return plan


def offcentre(w, shift):
    """a band shifted by `shift` of its own width towards the side the price usually drifts back from (positive = up)"""
    def plan(b, s, st, pos):
        if pos:
            return None
        c = s * s * (1 + shift * w)
        sa, sb = band(math.sqrt(c), w)
        return [(1.0, sa, sb)]
    return plan


def patient(w, after_bars, seen):
    """like static, but if the price has sat OUTSIDE the band for `after_bars` bars in a row, move it to where the price is.
    `seen` is how far from the band the price must be for that to count"""
    def plan(b, s, st, pos):
        if not pos:
            sa, sb = band(s, w)
            st["out"] = 0
            return [(1.0, sa, sb)]
        _, sa, sb = pos[0]
        out = s < sa or s > sb
        st["out"] = st.get("out", 0) + 1 if out else 0
        if st["out"] >= after_bars:
            st["out"] = 0
            sa2, sb2 = band(s, w)
            return [(1.0, sa2, sb2)]
        return None
    return plan


def volwidth(k, lo, hi, every):
    """the width follows how far the price has moved in the last day; refreshed only every `every` bars"""
    def plan(b, s, st, pos):
        if pos and (b - st["b0"]) % every:
            return None
        if b < BARS_DAY + 1:
            w = lo
        else:
            win = close[b - BARS_DAY:b + 1] ** 2
            w = min(hi, max(lo, k * float(np.std(np.diff(np.log(win))) * math.sqrt(BARS_DAY))))
        if pos:
            L, sa, sb = pos[0]
            cur = (sb / sa) ** 2
            if abs(math.log(cur) - 2 * w) < 0.5 * 2 * w:  # not worth the cost
                return None
        sa, sb = band(s, w)
        return [(1.0, sa, sb)]
    return plan


def pulled(w, away, back_after):
    """StableBand's own behaviour in the replay: a band that is pulled out if the pool strays `away` x w, and put back
    at the SAME band when it returns and has stayed `back_after` bars. cash is held meanwhile (no fees, no price risk)"""
    def plan(b, s, st, pos):
        if "band" not in st:
            st["band"] = band(s, w)
            st["n"] = 0
        sa, sb = st["band"]
        centre = math.sqrt(sa * sb)
        far = abs(s - centre) / centre > away * w / 2
        if pos and far:
            st["n"] = 0
            st["held"] = True
            return []  # pull everything out, hold the cash
        if not pos:
            if far:
                st["n"] = 0
                return None
            st["n"] += 1
            if st["n"] >= back_after or not st.get("held"):
                st["held"] = False
                return [(1.0, sa, sb)]
        return None
    return plan


# ---------------------------------------------------------------------------------------------------------- report
def stress(plan, drop):
    """the loss of a one block depeg of `drop` against the plan's own position at the open, as a share of its value"""
    pos = []
    s0 = close[0]
    for wt, sa, sb in plan(0, s0, {"b0": 0}, []):
        pos.append(_make(CAP * wt, s0, sa, sb) )
    after = s0 * math.sqrt(1 - drop)
    v0 = sum(val(L, sa, sb, s0)[0] for L, sa, sb in pos)
    v1 = sum(val(L, sa, sb, after)[0] for L, sa, sb in pos)
    return (v1 / v0 - 1) * 100


def report(rows):
    tw = twin()
    tw1, tw2 = twin(0, HALF), twin(HALF, NBU - HALF)
    d = DAYS
    print(f"days {d}; twin APR {apr(np.r_[CAP, tw], d):.2f}")
    print(f"{'version':44s} {'excess pts/yr':>13s} {'1st half':>9s} {'2nd half':>9s} {'moves':>6s} {'-5% depeg':>10s}")
    out = {}
    for name, plan in rows:
        nav, mv = run(plan)
        n1, _ = run(plan, 0, HALF)
        n2, _ = run(plan, HALF, NBU - HALF)
        e = excess(nav, tw, d)
        e1, e2 = excess(n1, tw1, d / 2), excess(n2, tw2, d / 2)
        try:
            sx = stress(plan, 0.05)
        except Exception:
            sx = float("nan")
        out[name] = (e, e1, e2, mv, sx)
        print(f"{name:44s} {e:13.2f} {e1:9.2f} {e2:9.2f} {mv:6d} {sx:9.1f}%")
    return out


if __name__ == "__main__":
    bp = 1e-4
    report([
        ("static +-2bp (StableBand narrow)", static((1.0, 2 * bp))),
        ("static +-5bp (StableBand)", static((1.0, 5 * bp))),
        ("static +-10bp (StableBand)", static((1.0, 10 * bp))),
        ("static +-20bp", static((1.0, 20 * bp))),
        ("ladder 70% +-5bp, 30% +-50bp", static((0.7, 5 * bp), (0.3, 50 * bp))),
        ("ladder 50% +-3bp, 30% +-10bp, 20% +-50bp", static((0.5, 3 * bp), (0.3, 10 * bp), (0.2, 50 * bp))),
        ("peg-centred +-5bp", anchored(5 * bp)),
        ("peg-centred +-10bp", anchored(10 * bp)),
        ("shifted +30% up, +-5bp", offcentre(5 * bp, 0.3)),
        ("shifted -30% down, +-5bp", offcentre(5 * bp, -0.3)),
        ("patient +-5bp, move after 1 day outside", patient(5 * bp, BARS_DAY, 0)),
        ("patient +-5bp, move after 3 days outside", patient(5 * bp, 3 * BARS_DAY, 0)),
        ("width follows volatility 2x, 3-30bp, daily", volwidth(2, 3 * bp, 30 * bp, BARS_DAY)),
        ("pulled when 4x away, back after 1h", pulled(5 * bp, 4, 12)),
    ])
