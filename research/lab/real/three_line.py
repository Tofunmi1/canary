"""Three-line chart data: passive vs naive full-capital curator vs Canary vault, real 180-day swaps.
usage: python3 three_line.py swaps.json LPFEE out_prefix
Design: incumbent = passive full-range twin (so the benchmark is max(twin, range twin)); candidate weight = w0 * W (betting rule),
scored once per day (rule B). Range twin is re-based every 60 days at the candidate's width. Fee on excess is not charged here."""
import sys, json, math, statistics as st
import numpy as np
import real_replay as RR
from real_replay import run, close, BARS_DAY, DAYS, NBU
LD = 60; W0 = 0.01; M = 20.0; LAM = 0.5; LOSSLIM = 0.10   # sleeve is frozen (weight 0) after one day losing more than LOSSLIM vs passive
price = close[:NBU] ** 2

def epochs(nav, dl, pr0):
    n = len(nav) // BARS_DAY; raw = []; hed = []
    for k in range(n):
        j0 = k * BARS_DAY; j1 = min((k + 1) * BARS_DAY, len(nav) - 1)
        rc = nav[j1] / nav[j0] - 1; rp = pr0[min(j1, len(pr0) - 1)] / pr0[j0] - 1
        raw.append(rc); hed.append(rc - dl[j0] * rp)
    return np.array(raw), np.array(hed)

def wad(b0): return min(0.15, max(0.015, RR.KADAPT * RR.sigday(b0)))

def range_twin_hed(width_fn):
    out = []
    for s0 in range(0, DAYS, LD):
        nd = min(LD, DAYS - s0); b0 = s0 * BARS_DAY; nb = nd * BARS_DAY
        w = width_fn(b0)
        nav, dl, _ = run('static', b0, nb, w)
        _, h = epochs(nav, dl, close[b0:b0 + nb] ** 2)
        out += list(h[:nd])
    return np.array(out)

def canary(r_c, h_c, bench, b):
    W = 1.0; w_hist = []; r_v = []; frozen = False
    for k in range(len(r_c)):
        w = 0.0 if frozen else W0 * W; w_hist.append(w)
        r_v.append((1 - w) * R_TWIN[k] + w * r_c[k])
        if r_c[k] - R_TWIN[k] < -LOSSLIM: frozen = True
        s = max(-1, min(1, (h_c[k] - bench[k]) / b))
        W = min(M, W * (1 + LAM * s))
    return np.array(r_v), np.array(w_hist)

def curve(r): return 100 * np.cumprod(1 + r)
def mdd(c):
    pk = np.maximum.accumulate(c); return float(((c - pk) / pk).min()) * 100

tw = run('twin'); R_TWIN, H_TWIN = epochs(tw[0], tw[1], price)
cands = {}
ad = run('adapt'); cands['Volatility-adaptive curator'] = (*epochs(ad[0], ad[1], price), lambda b0: wad(b0))
ag = run('inc', 0, None, 0.02); cands['Aggressive curator (re-centres at +-2%)'] = (*epochs(ag[0], ag[1], price), lambda b0: 0.02)
# rugger: the adaptive curator, then a 25% loss on day 40
rr, rh = epochs(ad[0], ad[1], price); rr = rr.copy(); rh = rh.copy(); rr[40] = (1 + rr[40]) * 0.75 - 1; rh[40] -= 0.25
cands['Rugger (adaptive, then a 25% loss on day 40)'] = (rr, rh, lambda b0: wad(b0))

# sleeper (SYNTHETIC adversary, not data): beats passive by 0.2%/day for 60 days to earn trust, then loses 50% in one day
sr = R_TWIN + 0.002; sr = sr.copy(); sr[60] = (1 + R_TWIN[60]) * 0.5 - 1; sh = H_TWIN + 0.002; sh = sh.copy(); sh[60] = H_TWIN[60] - 0.5
cands['Sleeper (synthetic: +0.2%/day for 60 days, then -50% in a day)'] = (sr, sh, None)

# bet scale fixed from the adaptive curator's excess, then reused for every candidate (no per-candidate tuning)
rt_ad = range_twin_hed(lambda b0: wad(b0))
bench_ad = np.maximum(H_TWIN, rt_ad)
b = 3 * st.pstdev(list(cands['Volatility-adaptive curator'][1] - bench_ad))
print(f"pool lpFee {RR.LPFEE}, {DAYS} days, bet scale b={b*100:.3f}%")
out = {'days': DAYS, 'b': b, 'passive': list(curve(R_TWIN)), 'panels': {}}
print(f"{'candidate':48s} {'passive':>8s} {'naive':>8s} {'Canary':>8s} | max drawdown naive / Canary / passive | avg weight, max weight")
for name, (r_c, h_c, wf) in cands.items():
    rt = H_TWIN if wf is None else (rt_ad if name.startswith(('Volatility', 'Rugger')) else range_twin_hed(wf))
    bench = np.maximum(H_TWIN, rt)
    r_v, wh = canary(r_c, h_c, bench, b)
    cn, cv, cp = curve(r_c), curve(r_v), curve(R_TWIN)
    out['panels'][name] = {'naive': list(cn), 'canary': list(cv), 'weight': list(wh)}
    print(f"{name:48s} {cp[-1]-100:7.1f}% {cn[-1]-100:7.1f}% {cv[-1]-100:7.1f}% | {mdd(cn):6.1f} / {mdd(cv):6.1f} / {mdd(cp):6.1f} | {wh.mean()*100:.2f}%, {wh.max()*100:.2f}%")
json.dump(out, open(sys.argv[3] + '_series.json', 'w'))
