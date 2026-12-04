"""Winners across market windows (research prototype): per pool and window, hedged winners (truth APR > 0, t >= 2), dual-gate winners (raw >= -2% APR vs twin),
oracle-judge winners (judge APR > 0, t >= 2 and truth also winner), twin APR.  usage: python3 -I windows.py"""
import json, os
POOLS = [('ethusdc3000', 'ETH/USDC 0.3%'), ('ethusdt3000', 'ETH/USDT 0.3%'), ('wbtcusdc3000', 'WBTC/USDC 0.3%'), ('wbtcusdt3000', 'WBTC/USDT 0.3%'), ('usdccbbtc3000', 'USDC/cbBTC 0.3%'), ('ethlink3000', 'ETH/LINK 0.3%'), ('ethuni3000', 'ETH/UNI 0.3%'), ('ethwbtc3000', 'ETH/WBTC 0.3%'), ('ethdai3000', 'ETH/DAI 0.3%')]
WIN = [('bull', 'rising (bull)'), ('gap', 'crash (gap)'), ('s5', 'falling (main)')]
KEY = 'orc_0.005_3600.0'
EXCLUDE = set()   # price-record anomaly: one swap pushed the pool through an empty range (price 6.5e6 for 8 blocks); marking a hedge there gives -3e4 excess
def get(tag, w):
    f = f'sum_{tag}_{w}.json' if w != 's5' else f'sum_{tag}_s5.json'
    if (tag, w) in EXCLUDE or not os.path.exists(f): return None
    d = json.load(open(f)); return d if 'strategies' in d else None
print(f"{'pool':16s} | " + " | ".join(f"{lab:^34s}" for _, lab in WIN))
print(f"{'':16s} | " + " | ".join(f"{'twin APR':>8s} {'hedged':>6s} {'dual':>5s} {'oracle':>6s} {'of':>4s}" for _ in WIN))
tot = {w: [0, 0, 0, 0] for w, _ in WIN}
for tag, lab in POOLS:
    cells = []
    for w, _ in WIN:
        d = get(tag, w)
        if d is None: cells.append(f"{'not run':^34s}"); continue
        S = d['strategies']; nm = [k for k in S if k != 'full' and KEY in S[k]]
        wn = [k for k in nm if S[k]['truth'] > 0 and S[k]['t_truth'] >= 2]; dg = [k for k in wn if S[k]['raw'] >= -2]
        ow = [k for k in wn if S[k][KEY]['apr'] > 0 and S[k][KEY]['t'] >= 2]
        for i, v in enumerate((len(wn), len(dg), len(ow), len(nm))): tot[w][i] += v
        cells.append(f"{d['twin_truth']:7.1f}% {len(wn):6d} {len(dg):5d} {len(ow):6d} {len(nm):4d}")
    print(f"{lab:16s} | " + " | ".join(cells))
print(f"{'all':16s} | " + " | ".join(f"{'':8s} {tot[w][0]:6d} {tot[w][1]:5d} {tot[w][2]:6d} {tot[w][3]:4d}" for w, _ in WIN))
