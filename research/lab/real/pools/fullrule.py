"""Full-rule replay (research prototype): which candidates win when the benchmark is the rule Canary advertises, and what do they earn for an unhedged depositor?
usage: python3 -I fullrule.py                      reads sum_*_v2.json (judge.py with the frozen own-entry control, raw baselines and the P&L decomposition)

Scores (all per-epoch on the oracle judge, 0.5% / 1h feed, summed per day):
  H   hedged excess over the full-range twin            (the old score: 'orc')
  F   FULL RULE  h_cand - max(h_incumbent, h_full, h_frozen_own_entry)   (incumbent = full-range twin in this replay)
  O   management effect only: h_cand - h_frozen_own_entry
  RF  RAW net excess over the full-range twin           (what an unhedged depositor holds instead)
  RS  RAW net excess over a declared static +-50% range (an ordinary-LP baseline)
A 'winner' on a score: APR > 0 and ordinary daily t >= 2 over the whole window (the same rule as windows.py; no autocorrelation correction)."""
import json, os, glob, sys, numpy as np
KEY = '0.005_3600.0'
SC = {'H': 'orc_' + KEY, 'F': 'orcF_' + KEY, 'O': 'orcO_' + KEY, 'RF': 'orcRF_' + KEY, 'RS': 'orcRS_' + KEY}
FLOOR_SWAPS, FLOOR_USD = 100, 1000
FAM = lambda k: k.split()[0]
POOLS = ['wbtcusdc3000', 'wbtcusdt3000', 'ethusdc3000', 'ethusdt3000', 'usdccbbtc3000', 'ethlink3000', 'ethuni3000', 'ethwbtc3000', 'ethdai3000']
WIN = [('bull', 'rising'), ('gap', 'crash'), ('s5', 'falling')]

def load():
    out = {}
    for p in POOLS:
        for w, _ in WIN:
            f = f'sum_{p}_{w}_v2.json'
            if os.path.exists(f):
                d = json.load(open(f))
                if d['swaps_per_day'] >= FLOOR_SWAPS and d['fees_usd_per_day'] >= FLOOR_USD: out[(p, w)] = d
    return out

def won(v, s):
    return s in v and v[s]['apr'] > 0 and v[s]['t'] >= 2

if __name__ == '__main__':
    D = load()
    print(f"{len(D)} pool-windows above the revenue floor ({FLOOR_SWAPS} swaps/day and ${FLOOR_USD}/day)\n")
    print(f"{'pool':14s} {'win':8s} {'cand':>4s} | {'H':>3s} {'F':>3s} {'O':>3s} {'RF':>3s} {'RS':>3s} | F and dual (raw >= -2% vs full)   F winners")
    tot = {k: 0 for k in SC}; totd = 0; totc = 0; Fw = []
    for (p, w), d in D.items():
        S = {k: v for k, v in d['strategies'].items() if k != 'full' and SC['F'] in v}
        n = {k: sum(won(v, s) for v in S.values()) for k, s in SC.items()}
        dual = [k for k, v in S.items() if won(v, SC['F']) and v['raw'] >= -2]
        for k in SC: tot[k] += n[k]
        totd += len(dual); totc += len(S)
        for k, v in S.items():
            if won(v, SC['F']): Fw.append((p, w, k, v[SC['F']]['apr'], v[SC['F']]['t'], v[SC['RF']]['apr'], v[SC['RS']]['apr'] if SC['RS'] in v else float('nan'), v['stops']))
        print(f"{p:14s} {w:8s} {len(S):4d} | {n['H']:3d} {n['F']:3d} {n['O']:3d} {n['RF']:3d} {n['RS']:3d} | {len(dual):3d}                                 " + ", ".join(k for k, v in S.items() if won(v, SC['F']))[:60])
    print(f"{'total':14s} {'':8s} {totc:4d} | {tot['H']:3d} {tot['F']:3d} {tot['O']:3d} {tot['RF']:3d} {tot['RS']:3d} | {totd:3d}")
    print("\nfull-rule winners (pool, window, strategy: F APR, t, raw vs full-range APR, raw vs static50 APR, stops):")
    for r in sorted(Fw, key=lambda r: -r[3]): print(f"  {r[0]:14s} {r[1]:8s} {r[2]:14s} F {r[3]:+6.2f} t {r[4]:4.1f} | raw vs full {r[5]:+7.2f} | raw vs static50 {r[6]:+7.2f} | stops {r[7]}")

    print("\nby family (median across pool-windows above the floor; APR points):")
    print(f"{'family':11s} {'n':>4s} | {'H':>7s} {'F':>7s} {'O':>7s} | {'RF':>7s} {'RS':>7s} | vs full-range twin: {'d fees':>7s} {'d pos':>7s} {'d cost':>7s} {'total':>7s}")
    fams = {}
    for (p, w), d in D.items():
        td = d['twin_dec']
        for k, v in d['strategies'].items():
            if k == 'full' or SC['F'] not in v: continue
            fams.setdefault(FAM(k), []).append((v[SC['H']]['apr'], v[SC['F']]['apr'], v[SC['O']]['apr'], v[SC['RF']]['apr'], v[SC['RS']]['apr'] if SC['RS'] in v else np.nan,
                                                  v['dec']['fees'] - td['fees'], v['dec']['pos'] - td['pos'], -(v['dec']['cost'] - td['cost']), v['dec']['total'] - td['total']))
    for f, rows in fams.items():
        a = np.array(rows); m = np.nanmedian(a, 0)
        print(f"{f:11s} {len(a):4d} | {m[0]:+7.2f} {m[1]:+7.2f} {m[2]:+7.2f} | {m[3]:+7.2f} {m[4]:+7.2f} | {'':20s}{m[5]:+7.2f} {m[6]:+7.2f} {m[7]:+7.2f} {m[8]:+7.2f}")

    print("\npersistence: candidates that win on a score in window A, their score in the next window B (same configuration)")
    print(f"{'score':5s} {'winners':>8s} {'still win':>10s} {'median B':>9s} {'share B>0':>10s} | median raw vs full in B  median raw vs static50 in B")
    PAIRS = [('bull', 'gap'), ('gap', 's5')]
    for sc in ('H', 'F', 'O', 'RF', 'RS'):
        W = [];
        for p in POOLS:
            for a, b in PAIRS:
                if (p, a) not in D or (p, b) not in D: continue
                for k, v in D[(p, a)]['strategies'].items():
                    if k == 'full' or SC[sc] not in v or not won(v, SC[sc]) or k not in D[(p, b)]['strategies']: continue
                    u = D[(p, b)]['strategies'][k]; W.append((u[SC[sc]]['apr'], won(u, SC[sc]), u[SC['RF']]['apr'], u[SC['RS']]['apr'] if SC['RS'] in u else np.nan))
        if not W: print(f"{sc:5s} {0:8d}"); continue
        a = np.array(W, float)
        print(f"{sc:5s} {len(a):8d} {int(a[:,1].sum()):4d} ({100*a[:,1].mean():3.0f}%) {np.median(a[:,0]):+9.2f} {100*np.mean(a[:,0] > 0):9.0f}% | {np.median(a[:,2]):+10.2f} {np.nanmedian(a[:,3]):+22.2f}")
