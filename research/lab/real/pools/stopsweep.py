"""Stop-level sweep (research prototype): hedged winners, dual-gate winners, worst epoch and stop count by Leash stop level, per pool and window.
usage: python3 -I stopsweep.py     (reads sum_<pool>_<win>_stp<L>.json for L in 25, 100, 200, off and the 0.5% baseline sum_<pool>_{s5,bull,gap}.json)"""
import json, os, numpy as np
POOLS = ['wbtcusdc3000', 'wbtcusdt3000', 'ethusdc3000']; WINS = ['main', 'bull', 'gap']
LV = [('0.25%', 'stp25'), ('0.5%', None), ('1%', 'stp100'), ('2%', 'stp200'), ('off', 'stpoff')]
def get(pool, win, lv):
    if lv is None: f = f"sum_{pool}_{'s5' if win == 'main' else win}.json"
    else: f = f"sum_{pool}_{win}_{lv}.json"
    if not os.path.exists(f): return None
    d = json.load(open(f)); return d if 'strategies' in d else None
print(f"{'stop':>6s} | {'hedged winners':>14s} {'dual-gate':>9s} | {'median worst epoch %':>20s} {'p90 worst %':>11s} | {'stops/yr (median)':>17s} | {'losers still >-1% worst epoch':>29s}")
for name, lv in LV:
    wn = dg = n = 0; worst = []; stops = []; bad = 0; tot = 0
    for pool in POOLS:
        for win in WINS:
            if pool == 'ethusdc3000' and win == 'bull': continue    # not swept (no winners at the baseline either)
            d = get(pool, win, lv)
            if d is None: continue
            S = {k: v for k, v in d['strategies'].items() if k != 'full'}
            n += 1
            w = [k for k, v in S.items() if v['truth'] > 0 and v['t_truth'] >= 2]; wn += len(w); dg += sum(1 for k in w if S[k]['raw'] >= -2)
            for k, v in S.items():
                worst.append(v['worst_epoch']); stops.append(v['stops'] / (181 / 365)); tot += 1; bad += v['worst_epoch'] < -1
    print(f"{name:>6s} | {wn:14d} {dg:9d} | {np.median(worst):20.2f} {np.percentile(worst, 10):11.2f} | {np.median(stops):17.1f} | {bad:6d} of {tot:4d}   ({n} pool-windows)")
