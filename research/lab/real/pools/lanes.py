"""What should count as a win? Two judges, evaluated on the same 14 pools x strategies.
 Lane H ('hedged'): the on-chain oracle judge (direction removed; stables: truth). A win = positive excess over the twin with t >= 2.
 Lane U ('unhedged'): excess over the twin of the position's raw value in token1 terms (what a depositor who holds it experiences), t >= 2.
 Dual gate: Lane H win AND raw excess >= -GATE APR over the same window."""
import sys, json, glob
import numpy as np
GATE = float(sys.argv[1]) if len(sys.argv) > 1 else 2.0
files = sorted(glob.glob('sum_*_s5.json')) + [f for f in sorted(glob.glob('sum_usdcusdt_*.json'))]
tot = dict(runs=0, H=0, U=0, both=0, dual=0)
print(f"{'pool':16s} {'runs':>4s} {'lane H':>7s} {'lane U':>7s} {'both':>5s} {'H, raw>=-%g%%'%GATE:>12s} | lane H winners: median raw APR, worst")
fam = {}
for f in files:
    d = json.load(open(f)); tag = f.split('sum_')[-1].replace('_s5.json', '').replace('.json', ''); S = d['strategies']
    H = []; U = []
    for nm, v in S.items():
        if 'orc_0.005_3600.0' in v: h = v['orc_0.005_3600.0']['apr'] > 0 and v['orc_0.005_3600.0']['t'] >= 2
        else: h = v['truth'] > 0 and v['t_truth'] >= 2
        u = v['raw'] > 0 and v['t_raw'] >= 2
        if h: H.append((nm, v))
        if u: U.append(nm)
        fam.setdefault(nm.split()[0], [0, 0, 0, 0])
        fam[nm.split()[0]][0] += 1; fam[nm.split()[0]][1] += int(h); fam[nm.split()[0]][2] += int(u); fam[nm.split()[0]][3] += int(h and v['raw'] >= -GATE)
    both = [nm for nm, _ in H if nm in U]; dual = [nm for nm, v in H if v['raw'] >= -GATE]
    tot['runs'] += len(S); tot['H'] += len(H); tot['U'] += len(U); tot['both'] += len(both); tot['dual'] += len(dual)
    raws = [v['raw'] for _, v in H]
    print(f"{tag:16s} {len(S):4d} {len(H):7d} {len(U):7d} {len(both):5d} {len(dual):12d} | " + (f"{np.median(raws):+7.1f} {min(raws):+7.1f}" if raws else "-"))
print(f"\nall pools: {tot['runs']} runs; lane H wins {tot['H']}; lane U wins {tot['U']}; both {tot['both']}; dual gate (H and raw >= -{GATE:g}% APR) {tot['dual']}")
print("\nby family: runs, lane H wins, lane U wins, dual-gate wins")
for k, (n, h, u, dg) in sorted(fam.items()): print(f"  {k:11s} {n:3d} {h:3d} {u:3d} {dg:3d}")
