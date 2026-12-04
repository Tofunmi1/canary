"""Self-financing checkpoints: judge accuracy as the per-checkpoint fee budget grows (research prototype).
usage: python3 -I feebudget.py   (reads sum_<pool>_<win>.json = no gate and sum_<pool>_<win>_fee<N>.json = fee-budget gate; win s5 = main window)"""
import json, os, numpy as np
KEY = 'orc_0.005_3600.0'; GASUSD = 658000 * 5e-9 * 1800   # 658k gas, 5 gwei, ETH $1,800
# pool, window tag, label, fees $/day in that window's swap record (volume-weighted from the swap files; main window values from pool_scope.py)
RUNS = [('ethdai3000', 's5', 'ETH/DAI main', 952), ('wbtcusdt3000', 's5', 'WBTC/USDT main', 2347), ('wbtcusdc3000', 's5', 'WBTC/USDC main', 2778),
        ('wbtcusdt3000', 'gap', 'WBTC/USDT crash', None), ('wbtcusdc3000', 'gap', 'WBTC/USDC crash', None), ('ethlink3000', 'gap', 'ETH/LINK crash', None),
        ('wbtcusdc3000', 'bull', 'WBTC/USDC rising', None)]
def rank(x): return np.argsort(np.argsort(x)).astype(float)
print(f"gas per checkpoint ${GASUSD:.2f}\n{'pool/window':18s} {'fee budget $':>12s} {'cp/day':>7s} {'gas $/day':>9s} | {'rank agr':>8s} {'winners found':>14s} {'false alarms':>12s}")
for tag, w, lab, fees in RUNS:
    for b in [0, 59, 118, 296]:
        f = f'sum_{tag}_{w}.json' if b == 0 else (f'sum_{tag}_{w}_fee{b}.json' if w != 's5' else f'sum_{tag}_fee{b}.json')
        if not os.path.exists(f): continue
        d = json.load(open(f)); S = d['strategies']; nm = [k for k, v in S.items() if k != 'full' and KEY in v]
        cp = [v for k, v in d['checkpoints_per_day'].items() if k.startswith('0.005_3600')][0]
        tr = np.array([S[k]['truth'] for k in nm]); orc = np.array([S[k][KEY]['apr'] for k in nm]); to = np.array([S[k][KEY]['t'] for k in nm]); tt = np.array([S[k]['t_truth'] for k in nm])
        r = np.corrcoef(rank(tr), rank(orc))[0, 1]
        tw = (tr > 0) & (tt >= 2); ow = (orc > 0) & (to >= 2)
        pct = f" ({100 * cp * GASUSD / fees:.1f}% of fees)" if fees else ''
        print(f"{lab:18s} {b:12d} {cp:7.1f} {cp * GASUSD:9.0f}{pct:20s} | {r:8.2f} {int((tw & ow).sum()):6d} of {int(tw.sum()):2d}   {int((ow & ~tw).sum()):12d}")
