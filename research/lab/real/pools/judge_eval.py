"""Does a judge Canary can run on chain recover the continuous-hedge truth? usage: python3 -I judge_eval.py sum_*.json
Per oracle setting: Spearman rank agreement with truth across strategies; recall of hedged winners (truth>0, t>=2) as oracle-judge
winners (apr>0, t>=2); false alarms (oracle winner while truth<0); and Canary's valid betting rule (unclipped, kappa<=50, cap 20)
run on the oracle judge's daily excess series: which strategies get promoted."""
import sys, json, math
import numpy as np
def spearman(a, b):
    if len(a) < 3: return float('nan')
    ra = np.argsort(np.argsort(a)); rb = np.argsort(np.argsort(b)); return float(np.corrcoef(ra, rb)[0, 1])
import os
KMAX = float(os.environ.get('KMAXEV', '50')); KAPPA = [k for k in [1, 3, 10, 30, 100, 200, 300] if k <= KMAX]; M = 20.0
def wealth(e, kmax=None):
    ks = KAPPA; Ws = np.ones((len(ks), len(e)))
    for a, kp in enumerate(ks):
        w = 1.0
        for i, x in enumerate(e): w = w * max(0.0, 1 + kp * x); Ws[a, i] = w
    return np.minimum(M, Ws.mean(0))
files = [f for f in sys.argv[1:] if 'usdcusdt' not in f]
cfgs = None; rows = []
for f in sorted(files):
    d = json.load(open(f)); S = d['strategies']; k0 = next(iter(S.values()))
    keys = [k for k in k0 if k.startswith('orc_')]
    if not keys: continue
    cfgs = keys; rows.append((f[4:-5], d, keys))
print(f"{'pool':14s} | rank agreement with truth: {'daily B':>8s} {'hourly B':>9s} " + " ".join(f"{k[4:]:>14s}" for k in cfgs))
agg = {k: dict(hit=0, win=0, fa=0, prom=0, promwin=0, promfalse=0) for k in cfgs + ['daily']}
for tag, d, keys in rows:
    S = d['strategies']; nm = [k for k in S if True]
    tr = np.array([S[k]['truth'] for k in nm]); rb = np.array([S[k]['ruleB'] for k in nm]); rh = np.array([S[k]['ruleB_h'] or 0 for k in nm])
    line = f"{tag:14s} | {'':26s}{spearman(rb, tr):8.2f} {spearman(rh, tr):9.2f} "
    for k in keys:
        oo = np.array([S[x][k]['apr'] for x in nm]); line += f"{spearman(oo, tr):14.2f} "
    print(line)
    for k in keys + ['daily']:
        for x in nm:
            v = S[x]; win = v['truth'] > 0 and v['t_truth'] >= 2
            if k == 'daily': ja, jt, series = v['ruleB'], 0, None
            else: ja, jt, series = v[k]['apr'], v[k]['t'], np.array(v[k]['d'])
            jwin = (ja > 0 and jt >= 2) if k != 'daily' else (ja > 0 and v['t_truth'] >= 2 and False)
            if win:
                agg[k]['win'] += 1; agg[k]['hit'] += int(jwin)
            if jwin and v['truth'] < 0: agg[k]['fa'] += 1
            if series is not None:
                W = wealth(series); promo = W.max() >= 19.98
                agg[k]['prom'] += int(promo); agg[k]['promwin'] += int(promo and win); agg[k]['promfalse'] += int(promo and v['truth'] < 0)
print("\nacross the volatile pools (strategy runs counted over every pool):")
print(f"{'judge':22s} {'hedged winners':>14s} {'recovered':>10s} {'false alarms':>13s} | betting promotions: {'total':>5s} {'real winners':>12s} {'losers':>7s}")
for k in cfgs:
    a = agg[k]; dev, hb = k.split('_')[1:]
    print(f"{f'oracle {float(dev)*100:g}% / {float(hb)/3600:g}h':22s} {a['win']:14d} {a['hit']:10d} {a['fa']:13d} | {'':19s}{a['prom']:5d} {a['promwin']:12d} {a['promfalse']:7d}")
cp = {k: np.mean([d['checkpoints_per_day'][k[4:]] for _, d, _ in rows]) for k in cfgs}
print("checkpoints per day (mean over pools): " + ", ".join(f"{k[4:]} -> {v:.0f}" for k, v in cp.items()))
