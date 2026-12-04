"""poke() model: judge accuracy when a keeper takes the checkpoint D seconds after each oracle round instead of at the first swap (research prototype).
usage: python3 -I pokedelay.py"""
import json, os, numpy as np
KEY = 'orc_0.005_3600.0'
RUNS = [('wbtcusdc3000', 's5', 'WBTC/USDC main'), ('wbtcusdt3000', 's5', 'WBTC/USDT main'), ('wbtcusdc3000', 'gap', 'WBTC/USDC crash'), ('wbtcusdt3000', 'gap', 'WBTC/USDT crash'), ('ethlink3000', 'gap', 'ETH/LINK crash')]
def rank(x): return np.argsort(np.argsort(x)).astype(float)
print(f"{'pool/window':16s} {'delay':>6s} {'cp/day':>7s} | {'rank agr':>8s} {'winners found':>14s} {'false':>6s}")
tot = {}
for tag, w, lab in RUNS:
    for D in [0, 60, 300, 900]:
        f = f'sum_{tag}_{w}.json' if D == 0 else (f'sum_{tag}_poke{D}.json' if w == 's5' else f'sum_{tag}_{w}_poke{D}.json')
        if not os.path.exists(f): continue
        d = json.load(open(f)); S = d['strategies']; nm = [k for k, v in S.items() if k != 'full' and KEY in v]
        cp = [v for k, v in d['checkpoints_per_day'].items() if k.startswith('0.005_3600')][0]
        tr = np.array([S[k]['truth'] for k in nm]); orc = np.array([S[k][KEY]['apr'] for k in nm]); to = np.array([S[k][KEY]['t'] for k in nm]); tt = np.array([S[k]['t_truth'] for k in nm])
        r = np.corrcoef(rank(tr), rank(orc))[0, 1]; tw = (tr > 0) & (tt >= 2); ow = (orc > 0) & (to >= 2)
        a = tot.setdefault(D, [0, 0, 0, []]); a[0] += int((tw & ow).sum()); a[1] += int(tw.sum()); a[2] += int((ow & ~tw).sum()); a[3].append(r)
        print(f"{lab:16s} {D:5d}s {cp:7.1f} | {r:8.2f} {int((tw & ow).sum()):6d} of {int(tw.sum()):2d} {int((ow & ~tw).sum()):6d}")
print("\nall five: " + "; ".join(f"{D}s: {a[0]}/{a[1]} found, {a[2]} false, mean rank {np.mean(a[3]):.2f}" for D, a in sorted(tot.items())))
