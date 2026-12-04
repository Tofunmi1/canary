"""Cross-pool summary of judge.py runs. usage: python3 -I aggregate.py sum_*.json
hedged winner   : beats the full-range twin on the continuous-hedge truth with t >= 2
depositor winner: beats the twin unhedged (what a depositor holds) with t >= 2
promoted        : Canary's valid betting rule on rule-B epoch scores reached the cap (20x) at some point
false promotion : promoted while losing on truth"""
import sys, json
rows = []
for f in sys.argv[1:]:
    try: d = json.load(open(f))
    except Exception: continue
    rows.append((f.replace('sum_', '').replace('.json', ''), d))
print(f"{'pool':16s} {'twin':>6s} | {'hedged winners (truth APR, t)':48s} | {'depositor winners (raw APR, t)':44s} | both | promoted (W max) | false")
tot = dict(pools=0, strat=0, hedged=0, dep=0, both=0, prom=0, false=0)
for tag, d in sorted(rows):
    S = d['strategies']; tot['pools'] += 1; tot['strat'] += len(S)
    hw = [(k, v) for k, v in S.items() if v['truth'] > 0 and v['t_truth'] >= 2]
    dw = [(k, v) for k, v in S.items() if v['raw'] > 0 and v['t_raw'] >= 2]
    both = [k for k, _ in hw if k in dict(dw)]
    prom = [(k, v) for k, v in S.items() if v['W_max'] >= 19.98]
    false = [k for k, v in prom if v['truth'] < 0]
    tot['hedged'] += len(hw); tot['dep'] += len(dw); tot['both'] += len(both); tot['prom'] += len(prom); tot['false'] += len(false)
    fmt = lambda L, key, t: ', '.join(f"{k} {v[key]:+.1f} ({v[t]:.1f})" for k, v in sorted(L, key=lambda kv: -kv[1][key])[:3]) or '-'
    promoted = ', '.join(k + ' (%.0f)' % v['W_max'] for k, v in prom) or '-'
    print(f"{tag:16s} {d['twin_truth']:6.1f} | {fmt(hw, 'truth', 't_truth'):48s} | {fmt(dw, 'raw', 't_raw'):44s} | {len(both):4d} | {promoted:16s} | {len(false)}")
print(f"\n{tot['pools']} pools, {tot['strat']} strategy runs: {tot['hedged']} hedged winners, {tot['dep']} depositor winners, "
      f"{tot['both']} winners under both, {tot['prom']} promoted by the valid rule, {tot['false']} false promotions")
# by strategy family across pools
fam = {}
for tag, d in rows:
    for k, v in d['strategies'].items():
        f = k.split()[0]; fam.setdefault(f, []).append((tag, k, v))
print("\nby family: share of pool-runs that win hedged / unhedged / both; median truth APR")
for f, L in sorted(fam.items()):
    import statistics as st
    h = sum(1 for _, _, v in L if v['truth'] > 0 and v['t_truth'] >= 2); r = sum(1 for _, _, v in L if v['raw'] > 0 and v['t_raw'] >= 2)
    b = sum(1 for _, _, v in L if v['truth'] > 0 and v['t_truth'] >= 2 and v['raw'] > 0 and v['t_raw'] >= 2)
    print(f"  {f:11s} runs {len(L):3d}  hedged {h:3d}  unhedged {r:3d}  both {b:3d}  median truth {st.median(v['truth'] for _, _, v in L):8.2f}")
