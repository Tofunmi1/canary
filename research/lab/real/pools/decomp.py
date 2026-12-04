"""Where does raw excess go, how much of a hedged win is configuration versus management, and how large an edge could the full rule detect (research prototype)? usage: python3 -I decomp.py"""
import numpy as np
import sys, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fullrule import *
D = load(); n_days = 181
print("1. raw excess over the full-range twin, decomposed (median APR points across pool-windows above the floor)")
print("   fees = fee income difference; adverse = hedged position effect (inventory P&L net of exposure: what LVR costs the candidate, positive = better than twin); cost = conversions; directional = exposure difference marked to price")
print(f"{'family':11s} {'n':>4s} | {'fees':>7s} {'adverse':>8s} {'cost':>7s} {'direct.':>8s} | {'raw total':>9s}")
rows = {}
for (p, w), d in D.items():
    td = d['twin_dec']
    for k, v in d['strategies'].items():
        if k == 'full' or SC['F'] not in v: continue
        df = v['dec']['fees'] - td['fees']; dc = -(v['dec']['cost'] - td['cost']); tot = v['dec']['total'] - td['total']
        hedged = v['truth']                                        # hedged excess vs twin (continuous hedge)
        adv = hedged - df - dc; direct = tot - hedged
        rows.setdefault(FAM(k), []).append((df, adv, dc, direct, tot))
for f, r in rows.items():
    m = np.median(np.array(r), 0); print(f"{f:11s} {len(r):4d} | {m[0]:+7.2f} {m[1]:+8.2f} {m[2]:+7.2f} {m[3]:+8.2f} | {m[4]:+9.2f}")
print("\n2. hedged winners (old score H): how much of the excess is the opening range (configuration) and how much is management (candidate minus its own frozen entry)")
cfg = []; mg = []; hh = []
for (p, w), d in D.items():
    for k, v in d['strategies'].items():
        if k == 'full' or SC['H'] not in v or not won(v, SC['H']): continue
        hh.append(v[SC['H']]['apr']); mg.append(v[SC['O']]['apr']); cfg.append(v[SC['H']]['apr'] - v[SC['O']]['apr'])
hh, mg, cfg = map(np.array, (hh, mg, cfg))
print(f"   {len(hh)} winners: median H {np.median(hh):+.2f}% APR = configuration {np.median(cfg):+.2f} + management {np.median(mg):+.2f}; management positive in {100*np.mean(mg>0):.0f}% of them; static families' management effect is stops only")
print("\n3. smallest edge the test could find: APR points at t = 2 over 181 days = 73000 * sd(daily score as a fraction) / sqrt(181)")
for sc in ('F', 'O', 'RF'):
    mde = {}
    for (p, w), d in D.items():
        for k, v in d['strategies'].items():
            if k == 'full' or SC[sc] not in v: continue
            x = np.array(v[SC[sc]]['d']); 
            if x.std() > 0: mde.setdefault(FAM(k), []).append(73000 * x.std(ddof=1) / np.sqrt(len(x)))
    print(f"   {sc:2s}: " + "  ".join(f"{f} {np.median(m):.1f}" for f, m in mde.items()) + "   (median detectable APR points, per family)")
