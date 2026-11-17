"""Stable-pair replay on real v4 swaps (USDC/USDT). usage: python3 stable_replay.py swaps.json LPFEE_PIPS
env: CAPUSD (default 1e6), COSTBP (default 0.1 = 0.1 bp of notional swapped), GASUSD (default 5)
Reuses the fee model and arrays from real_replay.py (validated on ETH/USDC against on-chain feeGrowthGlobal); only the strategy runner differs
because the volatile-pair width bounds do not make sense for a pair that lives within a few bp of 1."""
import os, sys, math, statistics as st
import numpy as np
import real_replay as RR
from real_replay import close, starts, fees_full, fees_range, val, openpos, BARS_DAY, DAYS, NBU
CAPUSD = float(os.environ.get("CAPUSD", 1e6)); COST = float(os.environ.get("COSTBP", 0.1)) * 1e-4; GAS = float(os.environ.get("GASUSD", 5))
CAP = CAPUSD * 1e6
WMIN, WMAX = 1e-5, 0.05

def sigday(b):
    n = BARS_DAY
    if b < n + 1: return 2e-4
    return RR.sigday(b)

def run(kind, b0=0, nb=None, width=None, k=None):
    nb = (NBU - b0) if nb is None else nb
    s0 = close[b0]
    if kind == 'twin':
        L = CAP / (2 * s0); nav = []; dl = []; fees = 0.0
        for j in range(nb):
            b = b0 + j; fees += fees_full(starts[b], starts[b + 1], L); v = 2 * L * close[b]
            nav.append(v + fees); dl.append(0.5 * v / (v + fees))
        return np.array(nav), np.array(dl), 0
    static = kind == 'static'
    wf = (lambda b: min(WMAX, max(WMIN, k * sigday(b)))) if kind == 'adapt' else (lambda b: width)
    w = wf(b0); L, sa, sb = openpos(CAP, s0, w); fees = 0.0; last = -10**9; rebal = 0; nav = []; dl = []
    for j in range(nb):
        b = b0 + j; fees += fees_range(starts[b], starts[b + 1], L, sa, sb); s = close[b]
        if not static and not (sa <= s <= sb) and j - last >= 12:
            v, ev = val(L, sa, sb, s); W0 = v + fees
            w = wf(b); Ln, san, sbn = openpos(W0, s, w); x_old = ev / (s * s); x_new = Ln * (1 / s - 1 / sbn)
            cost = COST * abs(x_old - x_new) * s * s + GAS * 1e6
            L, sa, sb = openpos(max(W0 - cost, 1.0), s, w); fees = 0.0; last = j; rebal += 1
        v, ev = val(L, sa, sb, s); nav.append(v + fees); dl.append(ev / (v + fees))
    return np.array(nav), np.array(dl), rebal

price = close[:NBU] ** 2
def epochs(nav, dl, pr0):
    n = len(nav) // BARS_DAY; raw = []; hed = []
    for e in range(n):
        j0 = e * BARS_DAY; j1 = min((e + 1) * BARS_DAY, len(nav) - 1)
        rc = nav[j1] / nav[j0] - 1; rp = pr0[min(j1, len(pr0) - 1)] / pr0[j0] - 1
        raw.append(rc); hed.append(rc - dl[j0] * rp)
    return np.array(raw), np.array(hed)

if __name__ == '__main__':
    dev = (close ** 2 - 1) * 1e4
    print(f"swaps {len(RR.R)}, days {DAYS}; price (token1 per token0): start {close[0]**2:.5f} end {close[NBU-1]**2:.5f} min {close.min()**2:.5f} max {close.max()**2:.5f}")
    print(f"deviation from 1.0000 in bp: mean abs {np.abs(dev).mean():.2f}, p99 {np.percentile(np.abs(dev),99):.2f}, max {np.abs(dev).max():.1f}; daily price sd (bp): {np.std(np.diff(np.log(close**2)))*math.sqrt(BARS_DAY)*1e4:.2f}")
    print(f"mean active liquidity {RR.Lact.mean():.3e}; swaps/day {len(RR.R)/DAYS:.0f}; pool LP fee income/day (USD) {RR.feeval.sum()/DAYS/1e6:.1f}; LPFEE {RR.LPFEE} pips; position capital ${CAPUSD:,.0f}; cost {COST*1e4:.2f} bp + ${GAS} gas")
    yrs = DAYS / 365
    tw = run('twin'); rtw, htw = epochs(tw[0], tw[1], price)
    print(f"\nfull-range passive twin: total {(tw[0][-1]/tw[0][0]-1)*100:.3f}%  (APR {((tw[0][-1]/tw[0][0])**(1/yrs)-1)*100:.2f}%)")
    rows = []
    def rep(name, r):
        nav, dl, rb = r; tot = nav[-1] / nav[0] - 1
        print(f"{name:34s} rebalances {rb:5d}  total {tot*100:8.3f}%  APR {((nav[-1]/nav[0])**(1/yrs)-1)*100:8.2f}%  vs twin {(tot-(tw[0][-1]/tw[0][0]-1))*100:+8.3f} pts")
    print("\nstatic bands (range choice, no skill):")
    for w in (0.00005, 0.0001, 0.0002, 0.0005, 0.001, 0.005, 0.02): rep(f"static +-{w*100:.3f}%", run('static', width=w))
    print("\nre-centering when out of range (min 12 bars apart):")
    for w in (0.0001, 0.0002, 0.0005, 0.001, 0.005): rep(f"recentre +-{w*100:.3f}%", run('rec', width=w))
    print("\nvolatility-adaptive width k*sigma_day:")
    for kk in (2.5, 5, 10): rep(f"adaptive k={kk}", run('adapt', k=kk))
