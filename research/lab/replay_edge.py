#!/usr/bin/env python3
"""Real-data replay: does a curator-quoted venue beat the actual pool on the SAME real flow?

Data: real Uniswap v3 USDC/WETH 0.05% swaps (swap events) + Binance ETHUSDT 1s closes (external price).
Actual LP edge per swap (USD, vs external price at the block time): value received - value paid, marked at ext. Includes fee and adverse selection.
Flow split by a rule that uses only information available at trade time:
  informed = trade direction pushes the pool toward ext AND the pre-trade gap exceeds INF_BP (profitable-after-fee arbitrage)
  noise    = everything else
Counterfactual curator venue with the SAME depth as the actual pool at that moment:
  noise swaps replay at P = mid_c*(1 +/- (h + impact/2)), mid_c = ext observed `a` seconds before the block timestamp;
  informed flow is regenerated endogenously: once per block the arbitrageur trades the quote to the point where marginal price = ext,
  LP edge = -(|g|-h)^2 * D/2, with D = USD of depth per unit relative price move (from the pool's own in-range liquidity).
Not modelled: flow elasticity (volume is held at actual), inventory risk, gas (reported separately), MEV ordering effects.
Caveats are printed with the results.
"""
import json, sys, math, statistics as st, os
D = sys.argv[1]
db = json.load(open(os.path.join(D, "swaps.json"))); closes = {int(k): v for k, v in json.load(open(os.path.join(D, "binance.json"))).items()}
swaps = db["swaps"]; lo, head, t_lo, t_hi = db["lo"], db["head"], db["t_lo"], db["t_hi"]
swaps.sort(key=lambda s: (s["block"], s["idx"]))
BTS = {int(k): v for k, v in json.load(open(os.path.join(D, "block_ts.json"))).items()}
def ts(block): return BTS[block]
def ext_at(t):
    t = int(round(t))
    for d in range(0, 8):
        if t - d in closes: return closes[t - d]
    return None
Q96 = 2 ** 96
def eth_price(sqrtP):                     # USDC per WETH from sqrtPriceX96 (token0 USDC 6dp, token1 WETH 18dp)
    ratio = (sqrtP / Q96) ** 2            # raw token1 per raw token0
    return 1e12 / ratio
FEE = 0.0005; INF_BP = 4e-4
rows = []; prev_p = None
for s in swaps:
    p_post = eth_price(s["sqrtP"]); t = ts(s["block"]); e = ext_at(t)
    if e is None or prev_p is None: prev_p = p_post; continue
    usdc = s["a0"] / 1e6; weth = s["a1"] / 1e18          # pool's point of view: + = pool receives
    q = abs(usdc)
    buy_eth = usdc > 0                                   # trader pays USDC, receives ETH
    gap_pre = e / prev_p - 1                             # ext relative to pool price before the swap
    informed = ((gap_pre if buy_eth else -gap_pre) > INF_BP)
    edge_actual = (usdc + weth * e)                      # received - paid, in USD at ext (usdc>0,weth<0 for buy)
    impact = abs(p_post / prev_p - 1)
    L_eff = s["L"] * math.sqrt(1.0) / 1.0
    # depth D (USD per unit relative price move): dP/P = 2*dy/(L*sqrtP_raw), dy in WETH wei
    sqrtraw = s["sqrtP"] / Q96
    D_usd = (s["L"] * sqrtraw / 2) / 1e18 * e if s["L"] > 0 else None
    rows.append(dict(t=t, block=s["block"], e=e, q=q, buy=buy_eth, informed=informed, edge=edge_actual, impact=impact, D=D_usd, gap=gap_pre))
    prev_p = p_post
days = (rows[-1]["t"] - rows[0]["t"]) / 86400
vol = sum(r["q"] for r in rows)
print(f"swaps {len(rows)}, window {days:.2f} days, volume ${vol/1e6:.1f}M, informed share by count {sum(r['informed'] for r in rows)/len(rows):.1%}, by volume {sum(r['q'] for r in rows if r['informed'])/vol:.1%}")
act_total = sum(r["edge"] for r in rows)
act_noise = sum(r["edge"] for r in rows if not r["informed"]); act_inf = sum(r["edge"] for r in rows if r["informed"])
print(f"ACTUAL pool LP edge vs ext:   total ${act_total/days:,.0f}/day  (noise-classed ${act_noise/days:,.0f}, informed-classed ${act_inf/days:,.0f})   = {act_total/vol*1e4:.2f} bp of volume")
by_block = {}
for r in rows: by_block.setdefault(r["block"], []).append(r)
def counterfactual(a, h):
    tot_noise = tot_inf = 0.0
    for blk, rs in by_block.items():
        t = rs[0]["t"]; mid = ext_at(t - a)
        if mid is None: continue
        for r in rs:
            if r["informed"]: continue
            pe = mid * (1 + (1 if r["buy"] else -1) * (h + r["impact"] / 2))
            tot_noise += (1 if r["buy"] else -1) * r["q"] * (pe / r["e"] - 1)
        # endogenous informed trade against the quote at block end
        e_end = ext_at(t)          # arb trades at the block time; quote information age is exactly a
        Ds = [r["D"] for r in rs if r["D"]]
        if e_end is None or not Ds: continue
        g = abs(e_end / mid - 1)
        if g > h: tot_inf += -((g - h) ** 2) * st.median(Ds) / 2
    return tot_noise, tot_inf
print("\nCURATOR-QUOTED venue on the SAME noise flow, informed flow regenerated vs the quote (USD/day; actual pool total above)")
print(f"{'info age a':>10} {'h bp':>5} | {'noise edge':>11} {'informed':>11} {'total':>11} | vs actual {'$/day':>10} {'bp vol':>7}")
for a in (0.5, 2, 6, 12):
    for hb in (0.5, 1, 2, 4):
        n, i = counterfactual(a, hb * 1e-4); tot = n + i
        print(f"{a:>9}s {hb:>5} | {n/days:11,.0f} {i/days:11,.0f} {tot/days:11,.0f} | {(tot-act_total)/days:+10,.0f} {tot/vol*1e4:7.2f}")
print("\nGas drag, one quote update per block: L1 ~ $0.15 x 7200 = $1,080/day; L2 ~ $0.002 x 7200 = $14/day (assumed costs).")
# sanity: how well does a 12s-old ext predict the pool's own price?
gaps = [abs(r["gap"]) for r in rows]
print(f"sanity: median |pool vs ext| gap before a swap = {st.median(gaps)*1e4:.2f} bp; p90 = {sorted(gaps)[int(len(gaps)*.9)]*1e4:.2f} bp")
print("CAVEATS: USDT vs USDC basis ignored; block timestamps linearly interpolated; tx time within block unknown; informed/noise split is a heuristic; volume not elastic; Binance 1s close used as ext; depth D from pool liquidity field.")
