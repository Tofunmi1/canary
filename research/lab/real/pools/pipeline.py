"""End-to-end promotion pipeline on the real series (research prototype).
Rule: daily hedged excess x (oracle judge) -> W <- W*max(0, 1+kappa x), promoted when W >= M AND the dual gate (daily raw excess vs twin >= -RAWFLOOR/365) held on each of the last PROMO epochs.
Reports, per pool-window: promotions, how many are true hedged winners (truth APR > 0, t >= 2 over the whole window), the day, and what the promoted strategy earned AFTER promotion (out-of-sample).
usage: KAPPA=200 M=50 PROMO=7 RAWFLOOR=0.02 python3 -I pipeline.py sum_*.json"""
import sys, json, os, numpy as np
KAP = float(os.environ.get('KAPPA', 200)); M = float(os.environ.get('M', 50)); PROMO = int(os.environ.get('PROMO', 7)); RF = float(os.environ.get('RAWFLOOR', 0.02)); KEY = 'orc_0.005_3600.0'; GATE = os.environ.get('GATE', 'epoch'); TRAIL = int(os.environ.get('TRAIL', 30))
tot = dict(n=0, true=0, false=0, days=[], oos_h=[], oos_r=[], cand=0, wins=0)
print(f"gate {GATE}; kappa {KAP:g} (b {100/KAP:.2f}%), M {M:g}, promotion needs {PROMO} consecutive gate-passing epochs at the cap, raw floor {RF*100:g}% APR")
print(f"{'pool-window':20s} {'promoted':>8s} {'true':>5s} {'false':>5s} | {'winners':>7s} | promoted: day, hedged APR after, raw APR after")
for f in sys.argv[1:]:
    d = json.load(open(f))
    if 'strategies' not in d: continue
    S = {k: v for k, v in d['strategies'].items() if k != 'full' and KEY in v and 'rawd' in v}
    if not S: continue
    tag = f.split('sum_')[-1][:-5]; rows = []; nw = 0
    for k, v in S.items():
        x = np.nan_to_num(np.array(v[KEY]['d'], float)); r = np.nan_to_num(np.array(v['rawd'], float)); n = min(len(x), len(r)); x, r = x[:n], r[:n]
        win = v['truth'] > 0 and v['t_truth'] >= 2; nw += win
        W = 1.0; run = 0; day = None
        for t in range(n):
            W = W * max(0.0, 1 + KAP * x[t])
            if GATE == 'epoch': g = r[t] >= -RF / 365
            elif GATE == 'cum': g = r[:t + 1].sum() >= -RF * (t + 1) / 365                       # cumulative raw excess since the sleeve started
            elif GATE == 'trail': g = r[max(0, t + 1 - TRAIL):t + 1].sum() >= -RF * min(t + 1, TRAIL) / 365   # trailing window
            elif GATE == 'cum0': g = r[:t + 1].sum() >= 0
            else: g = True
            ok = W >= M and g
            run = run + 1 if ok else 0
            if run >= PROMO: day = t + 1; break
        if day is not None:
            rest = slice(day, n); yrs = max(1, n - day) / 365
            rows.append((k, day, win, x[rest].sum() / yrs * 100 if day < n else float('nan'), r[rest].sum() / yrs * 100 if day < n else float('nan')))
    tr = [a for a in rows if a[2]]; fl = [a for a in rows if not a[2]]
    tot['n'] += len(rows); tot['true'] += len(tr); tot['false'] += len(fl); tot['cand'] += len(S); tot['wins'] += nw
    for a in rows:
        tot['days'].append(a[1])
        if not np.isnan(a[3]): tot['oos_h'].append(a[3]); tot['oos_r'].append(a[4])
    det = "; ".join(f"{a[0]} d{a[1]} {'W' if a[2] else 'F'} {a[3]:+.1f}/{a[4]:+.1f}" for a in rows[:4])
    print(f"{tag:20s} {len(rows):8d} {len(tr):5d} {len(fl):5d} | {nw:7d} | {det}")
print(f"\ntotal: {tot['n']} promotions of {tot['cand']} candidates ({tot['true']} true winners, {tot['false']} false) out of {tot['wins']} true winners; median promotion day {np.median(tot['days']) if tot['days'] else float('nan'):.0f}")
if tot['oos_h']: print(f"after promotion (out of sample, per pool-window rest-of-window): median hedged excess {np.median(tot['oos_h']):+.2f}% APR, median raw excess {np.median(tot['oos_r']):+.2f}% APR, share with positive raw {np.mean(np.array(tot['oos_r'])>0)*100:.0f}%")
