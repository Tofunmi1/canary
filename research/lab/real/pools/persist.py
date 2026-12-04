"""Persistence across windows (research prototype): do winners in one window earn in the next? Same strategy configuration, next 181-day window.
Hedged excess = truth APR vs twin; raw excess = unhedged return minus the twin's, APR. usage: python3 -I persist.py"""
import json, os, numpy as np
POOLS = ['ethusdc3000', 'wbtcusdc3000', 'wbtcusdt3000', 'usdccbbtc3000', 'ethlink3000']
def get(tag, w):
    f = f"sum_{tag}_{'s5' if w == 'main' else w}.json"
    if not os.path.exists(f): return None
    d = json.load(open(f)); return {k: v for k, v in d['strategies'].items() if k != 'full'} if 'strategies' in d else None
PAIRS = [('bull', 'gap'), ('gap', 'main')]
print(f"{'pool':14s} {'A->B':10s} | winners in A | in B: still winners | median hedged APR | median raw APR | share raw>0 | all strategies: corr(truth A, truth B)")
agg_h = []; agg_r = []; nw = 0; nstill = 0
for tag in POOLS:
    for a, b in PAIRS:
        A, B = get(tag, a), get(tag, b)
        if not A or not B: continue
        if tag == 'usdccbbtc3000' and a == 'bull': continue    # thin
        W = [k for k, v in A.items() if v['truth'] > 0 and v['t_truth'] >= 2 and k in B]
        common = [k for k in A if k in B]; c = np.corrcoef([A[k]['truth'] for k in common], [B[k]['truth'] for k in common])[0, 1]
        if not W: print(f"{tag:14s} {a+'->'+b:10s} | {0:12d} |"); continue
        h = [B[k]['truth'] for k in W]; r = [B[k]['raw'] for k in W]; st = sum(B[k]['truth'] > 0 and B[k]['t_truth'] >= 2 for k in W)
        agg_h += h; agg_r += r; nw += len(W); nstill += st
        print(f"{tag:14s} {a+'->'+b:10s} | {len(W):12d} | {st:3d} of {len(W):2d} ({100*st/len(W):3.0f}%)    | {np.median(h):+17.2f} | {np.median(r):+14.2f} | {100*np.mean(np.array(r)>0):10.0f}% | {c:+.2f}")
print(f"\nall: {nw} winners carried forward; {nstill} still winners ({100*nstill/nw:.0f}%); median hedged excess next window {np.median(agg_h):+.2f}% APR (share positive {100*np.mean(np.array(agg_h)>0):.0f}%); median raw excess {np.median(agg_r):+.2f}% APR (share positive {100*np.mean(np.array(agg_r)>0):.0f}%)")
