"""Build-time research, 2026-11-25 (part 1): freeze thresholds, fee vesting/clawback, poke reward economics, shrink vs widen.
usage: python3 -I misc_research.py   (reads sum_*_v2.json in this folder; same revenue floor as poscontrol.py)"""
import json, glob, math, numpy as np
rng = np.random.default_rng(25)
FLOOR_SW, FLOOR_USD = 100, 1000
b = 0.005
W = []   # (name, doc)
for f in sorted(glob.glob('sum_*_v2.json')):
    d = json.load(open(f))
    if d['swaps_per_day'] < FLOOR_SW or d['fees_usd_per_day'] < FLOOR_USD: continue
    W.append((f[4:-8], d))
print(f"{len(W)} pool-windows above the revenue floor")

# ---------------------------------------------------------------- D. freeze / stop: how big are single-epoch losses?
print("\n=== D. Single-epoch (daily) losses: does a freeze threshold ever bind beyond the stop? ===")
ex = []; rw = []; per_series_min_ex = []; per_series_min_raw = []; stops = 0; nser = 0
for n, d in W:
    for k, v in d['strategies'].items():
        if k == 'full' or 'sub' not in v: continue
        x = np.nan_to_num(np.array(v['sub'], float)); r = np.nan_to_num(np.array(v['rawd'], float))
        ex.append(x); rw.append(r); per_series_min_ex.append(x.min()); per_series_min_raw.append(r.min()); stops += v['stops']; nser += 1
ex = np.concatenate(ex); rw = np.concatenate(rw)
print(f"{nser} candidate series, {len(ex)} epochs, stops recorded in the replay: {stops}")
print("excess per epoch (vs full-range twin): share of epochs below each level")
for lv in (0.005, 0.01, 0.02, 0.05, 0.10): print(f"  excess < -{lv*100:4.1f}% : {np.mean(ex < -lv)*100:6.3f}% of epochs, {np.mean(np.array(per_series_min_ex) < -lv)*100:5.1f}% of series have one")
print("raw return per epoch (includes market direction): share below each level")
for lv in (0.01, 0.02, 0.05, 0.10, 0.20): print(f"  raw < -{lv*100:4.1f}% : {np.mean(rw < -lv)*100:6.3f}% of epochs, {np.mean(np.array(per_series_min_raw) < -lv)*100:5.1f}% of series have one")
print(f"worst single epoch excess: {ex.min()*100:.2f}%   worst raw: {rw.min()*100:.2f}%")

# ---------------------------------------------------------------- E. fee vesting + clawback (burn rule from guide ch.18)
print("\n=== E. Fee vesting and clawback: share of minted fee value that survives a vesting window V (epochs=days) ===")
S = []
for n, d in W:
    for k, v in d['strategies'].items():
        if k == 'full' or 'sub' not in v: continue
        x = np.nan_to_num(np.array(v['sub'], float))
        if len(x) > 60 and x.std() > 0: S.append(x - x.mean())
def paths(IR, N, T=181, BLK=5):
    out = []
    for _ in range(N):
        x = S[rng.integers(0, len(S))]; L = len(x); p = []
        while len(p) < T: s = rng.integers(0, L); p.extend(x[(s + np.arange(BLK)) % L])
        out.append(np.array(p[:T]) + IR / math.sqrt(365) * x.std())
    return out
def fee_survival(path, V):
    cum = np.cumsum(path); peak = 0.0; tr = []   # (mint_t, P, L)
    for t, c in enumerate(cum):
        if c > peak: tr.append((t, peak, c)); peak = c
    minted = sum(L - P for _, P, L in tr)
    kept = 0.0
    for t0, P, L in tr:
        end = min(t0 + V, len(cum) - 1); burn = 0.0
        for t in range(t0 + 1, end + 1):
            rev = min(max(L - cum[t], 0.0), L - P) / (L - P); burn = max(burn, rev)
        kept += (L - P) * (1 - burn)
    return minted, kept
print(f"{'IR':>4s} | minted (bp of NAV, 181d) | survival after vest V = " + "  ".join(f"{v:>4d}" for v in (0, 1, 3, 7, 14, 30, 60)))
for IR in (0, 3, 10):
    P = paths(IR, 1500); res = {}
    for V in (0, 1, 3, 7, 14, 30, 60):
        mk = 0; kp = 0
        for p in P:
            m, k_ = fee_survival(p, V); mk += m; kp += k_
        res[V] = kp / mk if mk else float('nan')
    mint = np.mean([fee_survival(p, 0)[0] for p in P]) * 1e4
    print(f"{IR:4d} | {mint:20.1f}     | " + "  ".join(f"{res[V]*100:3.0f}%" for V in (0, 1, 3, 7, 14, 30, 60)))

# ---------------------------------------------------------------- F. poke reward economics from the replay's own checkpoint counts
print("\n=== F. Poke gate and reward: fee income per oracle round vs the gas cost of a poke ===")
ETH = 1800.0; GWEI = 5e-9
rows = []
for n, d in W:
    ck = list(d['checkpoints_per_day'].values())[0]; fees = d['fees_usd_per_day']; rows.append((n, fees, ck, fees / ck))
fpc = np.array([r[3] for r in rows])
print(f"oracle rounds per day (0.5%/1h feed): median {np.median([r[2] for r in rows]):.0f}, range {min(r[2] for r in rows):.0f} to {max(r[2] for r in rows):.0f}")
print(f"pool fees per oracle round, USD: median {np.median(fpc):.0f}, 10th pct {np.quantile(fpc,0.1):.0f}, 90th pct {np.quantile(fpc,0.9):.0f}")
for G in (300_000, 658_000):
    cost = G * GWEI * ETH
    print(f"\n gas {G:,} at 5 gwei, ETH $1800 -> poke costs ${cost:.2f}; the 10x gate needs ${10*cost:.0f} of OUR fees per poke")
    print("  hook share of pool liquidity s -> pool-windows passing the gate every round | rounds per poke needed (median)")
    for s in (0.01, 0.05, 0.20, 1.0):
        ok = np.mean(s * fpc >= 10 * cost)
        need = np.median(np.ceil(10 * cost / (s * fpc)))
        print(f"   s = {s*100:5.1f}% : {ok*100:5.1f}% | {need:5.0f}")
    print(f"  percent-of-fees reward needed to repay one poke each round, at s = 5%: median {np.median(cost / (0.05 * fpc)) * 100:.1f}% of our fee income")

# ---------------------------------------------------------------- G. shrink vs widen for deleverage (analytic, uses the hook's own gap-loss definition)
print("\n=== G. Deleverage: shrink to the cap vs widen to fit it (analytic) ===")
SQ_UP, SQ_DN = math.sqrt(1.2), math.sqrt(0.8)
smin, smax = 1.0001 ** (-443610), 1.0001 ** 443610
def amounts(Lq, a, bb, s):
    s = min(max(s, a), bb); return Lq * (1 / s - 1 / bb), Lq * (s - a)
def val(Lq, a, bb, s):
    x, y = amounts(Lq, a, bb, s); return x * s * s + y
def hed(v0, d0, v1, ratio): return (v1 / v0 - 1) - d0 * (ratio - 1)
def gaploss(a, bb):
    v0 = val(1, a, bb, 1.0); d0 = amounts(1, a, bb, 1.0)[0] / v0
    tv0 = val(1, smin, smax, 1.0); td0 = amounts(1, smin, smax, 1.0)[0] / tv0
    worst = 0
    for sq in (SQ_UP, SQ_DN):
        g = sq; ratio = g * g
        sh = hed(tv0, td0, val(1, smin, smax, g), ratio) - hed(v0, d0, val(1, a, bb, g), ratio)
        worst = max(worst, sh)
    return worst
def rng_for(w): return 1 / math.sqrt(1 + w), math.sqrt(1 + w)
print("check against the spec's stress table (half-width -> stress loss of own value): spec says 0.002: 9.5%, 0.05: 8.3%, 0.2: 4.3%, 0.8: 1.1%")
for w in (0.002, 0.05, 0.2, 0.8):
    a, bb = rng_for(w); print(f"   w={w:5.3f}: {gaploss(a,bb)*100:5.2f}%")
vplF = val(1, smin, smax, 1.0)
print("\nincumbent holds half the pool (V0=0.5), budget = 2% of the pool; fee income is proportional to in-range liquidity L")
print(f"{'w0':>6s} | {'shrink: kept in range':>22s} | {'L shrink':>9s} | {'widen to w':>10s} | {'L widen':>8s} | widen/shrink L")
V0, B = 0.5, 0.02
for w0 in (0.002, 0.01, 0.05, 0.2):
    a, bb = rng_for(w0); l0 = gaploss(a, bb); vpl = val(1, a, bb, 1.0)
    keep = min(V0, B / l0) if l0 > 0 else V0
    Ls = keep / vpl + (V0 - keep) / vplF
    if l0 * V0 <= B: print(f"{w0:6.3f} | already inside the envelope"); continue
    lo, hi = w0, 50.0
    for _ in range(80):
        mid = (lo + hi) / 2; am, bm = rng_for(mid)
        if gaploss(am, bm) * V0 > B: lo = mid
        else: hi = mid
    am, bm = rng_for(hi); Lw = V0 / val(1, am, bm, 1.0)
    print(f"{w0:6.3f} | {keep/V0*100:20.1f}% | {Ls:9.4f} | {hi:10.3f} | {Lw:8.4f} | {Lw/Ls:6.2f}")
