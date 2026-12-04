"""Pool-scope table (research): per pool, tier, activity in dollars, twin economics, winners by window and by the dual gate.
usage: python3 -I pool_scope.py SCRATCH_DIR"""
import sys, json, os, numpy as np
S = sys.argv[1]; here = os.path.dirname(os.path.abspath(__file__))
# name, swaps file, token1 raw->USD scale (USD per raw token1), label, tier bp
POOLS = [('ethusdc3000', 'swaps_eth3000_exact.json', 1e-6, 'ETH/USDC', 30), ('ethusdt3000', 'swaps_ethusdt3000_exact.json', 1e-6, 'ETH/USDT', 30),
         ('wbtcusdc3000', 'swaps_wbtcusdc3000_exact.json', 1e-6, 'WBTC/USDC', 30), ('wbtcusdt3000', 'swaps_wbtcusdt3000_exact.json', 1e-6, 'WBTC/USDT', 30),
         ('usdccbbtc3000', None, None, 'USDC/cbBTC', 30), ('ethlink3000', None, None, 'ETH/LINK', 30), ('ethuni3000', None, None, 'ETH/UNI', 30),
         ('ethdai3000', 'swaps_ethdai3000_exact.json', 1e-18, 'ETH/DAI', 30), ('ethwbtc3000', None, None, 'ETH/WBTC', 30),
         ('ethusdc500', 'swaps_eth500_exact.json', 1e-6, 'ETH/USDC', 5), ('ethusdt500', 'swaps_ethusdt500_exact.json', 1e-6, 'ETH/USDT', 5),
         ('wbtcusdc500', 'swaps_wbtcusdc500_exact.json', 1e-6, 'WBTC/USDC', 5), ('ethwbtc500', None, None, 'ETH/WBTC', 5), ('ethwbtc100', None, None, 'ETH/WBTC', 1)]
def load(tag):
    for f in (f'sum_{tag}_s5.json', f'sum_{tag}.json'):
        p = os.path.join(here, f)
        if os.path.exists(p):
            d = json.load(open(p))
            if 'strategies' in d: return d
    return None
def wins(d):
    if not d: return None
    s = d['strategies']; w = [k for k, v in s.items() if v['truth'] > 0 and v['t_truth'] >= 2]
    g = [k for k in w if s[k]['raw'] >= -2]; u = [k for k, v in s.items() if v['raw'] > 0 and v['t_raw'] >= 2]
    return len(w), len(g), len(u)
print(f"{'pool':11s} {'tier':>5s} | {'fees $/day':>10s} {'swap med $':>10s} | {'twin APR':>8s} | falling window: hedged / dual-gate / unhedged | rising window: hedged")
for tag, fn, usd, lab, tier in POOLS:
    d = load(tag); w = wins(d); b = load(tag + '_bull'); wb = wins(b)
    fees = med = None
    if fn and os.path.exists(os.path.join(S, 'real', fn)):
        R = json.load(open(os.path.join(S, 'real', fn)))['rows']; a0 = np.array([r[2] for r in R], float); a1 = np.array([r[3] for r in R], float)
        px = np.array([(r[4] / 2.0 ** 96) ** 2 for r in R]); fee = np.array([r[7] for r in R], float) / 1e6
        val = (np.where(a0 > 0, a0 * px, a1)) * usd; days = (R[-1][0] - R[0][0]) * 12 / 86400
        fees = (val * fee).sum() / days; med = np.median(val)
    print(f"{lab:11s} {tier:4d}bp | {('%.0f' % fees) if fees else '-':>10s} {('%.0f' % med) if med else '-':>10s} | {('%+.1f%%' % d['twin_truth']) if d else '-':>8s} | "
          f"{(str(w[0])+' / '+str(w[1])+' / '+str(w[2])) if w else '-':>22s}{'':23s}| {(str(wb[0])) if wb is not None else 'not run'}")
