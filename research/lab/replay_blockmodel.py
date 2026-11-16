#!/usr/bin/env python3
"""Block-aggregate replay (no per-trade edge conditioning). Validates on the REAL pool first.
Per block b (real pool): V = total USD volume, D = depth (USD per unit relative price move, from pool liquidity),
 net pool price move over the block Delta = |P_end/P_start - 1|  ->  informed volume V_inf = min(V, D*Delta); noise volume V_n = V - V_inf.
Model of a venue with mid m, fee/spread h:  edge_b = V_n*h  -  (g - h)^2 * D / 2   (g = |ext_end/m - 1|, only if g > h)
VALIDATION: apply to the actual pool (m = pool price at block start, h = 5bp) and compare with the realized actual LP edge vs ext.
COUNTERFACTUAL: curator quote m = ext(t - a), spread h, SAME V_n and D."""
import json, sys, math, statistics as st, os
D_ = sys.argv[1]
db = json.load(open(os.path.join(D_, "swaps.json"))); closes = {int(k): v for k, v in json.load(open(os.path.join(D_, "binance.json"))).items()}
BTS = {int(k): v for k, v in json.load(open(os.path.join(D_, "block_ts.json"))).items()}
sw = sorted(db["swaps"], key=lambda s: (s["block"], s["idx"]))
Q96 = 2**96
def ext_at(t):
    t = int(round(t))
    for d in range(8):
        if t - d in closes: return closes[t - d]
price = lambda sp: 1e12 / ((sp / Q96) ** 2)
blocks = {}
for s in sw: blocks.setdefault(s["block"], []).append(s)
rows = []; prev_p = None
for b in sorted(blocks):
    ss = blocks[b]; t = BTS[b]; e = ext_at(t)
    p_end = price(ss[-1]["sqrtP"])
    if prev_p is None or e is None: prev_p = p_end; continue
    V = sum(abs(s["a0"]) / 1e6 for s in ss)
    realized = sum(s["a0"] / 1e6 + s["a1"] / 1e18 * e for s in ss)          # LP edge vs ext at block time, USD
    L = st.median([s["L"] for s in ss]); sq = ss[-1]["sqrtP"] / Q96
    Dd = (L * sq / 2) / 1e18 * e
    delta = abs(p_end / prev_p - 1)
    Vinf = min(V, Dd * delta); Vn = V - Vinf
    rows.append(dict(t=t, b=b, V=V, real=realized, D=Dd, e=e, p0=prev_p, p1=p_end, Vn=Vn, Vinf=Vinf))
    prev_p = p_end
days = (rows[-1]["t"] - rows[0]["t"]) / 86400; vol = sum(r["V"] for r in rows)
real_total = sum(r["real"] for r in rows)
print(f"blocks with swaps {len(rows)}, {days:.2f} days, volume ${vol/1e6:.1f}M; inferred noise share {sum(r['Vn'] for r in rows)/vol:.1%}")
print(f"REALIZED actual LP edge vs Binance: ${real_total/days:,.0f}/day = {real_total/vol*1e4:.2f} bp of volume")
def model_actual(h=5e-4):
    tot = 0.0
    for r in rows:
        g = abs(r["e"] / r["p0"] - 1)                 # pool price at block start vs ext at block time
        tot += r["Vn"] * h - (max(0, g - h) ** 2) * r["D"] / 2
    return tot
ma = model_actual()
print(f"MODEL of the actual pool (same formula): ${ma/days:,.0f}/day   (ratio model/realized = {ma/real_total if real_total else float('nan'):.2f}) -- validation of the block model")
fees_only = sum(r["Vn"] for r in rows) * 5e-4
print(f"  of which noise fee income ${fees_only/days:,.0f}/day; informed loss ${(ma-fees_only)/days:,.0f}/day")
def cf(a, h):
    tot = 0.0
    for r in rows:
        m = ext_at(r["t"] - a)
        if m is None: continue
        g = abs(r["e"] / m - 1)
        tot += r["Vn"] * h - (max(0, g - h) ** 2) * r["D"] / 2
    return tot
print("\nCURATOR-QUOTED venue, same noise volume and depth (USD/day). 'vs actual' compares with the REALIZED actual edge above.")
print(f"{'info age a':>10} {'h bp':>5} | {'edge $/day':>11} {'bp of vol':>9} | {'vs realized':>12}")
for a in (0.5, 2, 6, 12):
    for hb in (0.5, 1, 2, 4):
        c = cf(a, hb * 1e-4); print(f"{a:>9}s {hb:>5} | {c/days:11,.0f} {c/vol*1e4:9.2f} | {(c-real_total)/days:+12,.0f}")
print("\nGas: one update per block L1 ~ $1,080/day, L2 ~ $14/day (assumed unit costs).")
# how sensitive is validation to timing? model_actual using ext at t-2s
alt=0.0
for r in rows:
    e2=ext_at(r["t"]-2)
    if e2 is None: continue
    g=abs(e2/r["p0"]-1); alt+=r["Vn"]*5e-4-(max(0,g-5e-4)**2)*r["D"]/2
print(f"validation sensitivity: model of actual pool using ext at t-2s: ${alt/days:,.0f}/day")

# ---- calibration: scale the informed-loss term so the model reproduces the REAL pool's realized edge ----
inf_model = ma - fees_only
kappa = (real_total - fees_only) / inf_model        # realized informed loss / modelled informed loss
print(f"\nCALIBRATION: kappa = {kappa:.2f} (informed loss in the model is overstated by {1/kappa:.1f}x if kappa<1)")
def cf2(a, h, k):
    tot = 0.0
    for r in rows:
        m = ext_at(r["t"] - a)
        if m is None: continue
        g = abs(r["e"] / m - 1)
        tot += r["Vn"] * h - k * (max(0, g - h) ** 2) * r["D"] / 2
    return tot
print("CURATOR-QUOTED, calibrated informed loss (kappa) vs uncalibrated (kappa=1). USD/day edge and gain over REALIZED actual pool.")
print(f"{'a':>5} {'h bp':>5} | {'calibrated':>11} {'gain':>9} | {'uncalibrated':>12} {'gain':>9}")
for a in (0.5, 2, 6, 12):
    for hb in (1, 2, 4):
        c1 = cf2(a, hb*1e-4, kappa); c0 = cf2(a, hb*1e-4, 1.0)
        print(f"{a:>4}s {hb:>5} | {c1/days:11,.0f} {(c1-real_total)/days:+9,.0f} | {c0/days:12,.0f} {(c0-real_total)/days:+9,.0f}")
print("Per-day gas to subtract: L1 ~ $1,080, L2 ~ $14 (assumed).")
