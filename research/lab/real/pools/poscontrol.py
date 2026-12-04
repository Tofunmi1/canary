"""Positive control for the promotion rule (research prototype). usage: python3 -I poscontrol.py
Question: if a candidate has a KNOWN genuine edge on top of real LP noise, does the clipped betting-wealth rule promote it, and how fast?
Noise: the real per-epoch excess series ('sub', rule-B sub-epoch excess vs the full-range twin) of every candidate in every pool-window above the
revenue floor, each DEMEANED (so the null is exactly mean zero, keeping the real skew and fat tails), resampled by circular blocks of 5 epochs.
Injection: add mu_t = IR/sqrt(365) * sigma_series per epoch (sigma = that series' own daily std), i.e. a strategy whose true annual information ratio is IR.
Rule (hook, Round 4): W <- min(M, W (1 + kappa max(x, -b))), kappa = 1/b, b = 0.5%, M = 50, c_t = 1.  Horizons 181 and 365 epochs (daily epochs).
Caveat: 'sub' is the endpoint judge series, not the oracle-judge F series (which the summaries do not store)."""
import json, glob, os, numpy as np
b = 0.005; kap = 1 / b; M = 50.0; BLK = 5
rng = np.random.default_rng(21)
FLOOR_SW, FLOOR_USD = 100, 1000
S = []; SC = []
for f in sorted(glob.glob('sum_*_v2.json')):
    d = json.load(open(f))
    if d['swaps_per_day'] < FLOOR_SW or d['fees_usd_per_day'] < FLOOR_USD: continue
    for k, v in d['strategies'].items():
        if k == 'full' or 'sub' not in v: continue
        x = np.nan_to_num(np.array(v['sub'], float))
        if len(x) > 60 and x.std() > 0:
            S.append(x - x.mean()); xc = np.maximum(x, -b); SC.append((xc - xc.mean(), x.std()))
print(f"{len(S)} real noise series (mean removed); median daily sigma {np.median([s.std() for s in S])*100:.3f}%, median min epoch {np.median([s.min() for s in S])*100:.2f}%")

def draw(x, n):
    L = len(x); out = []; 
    while len(out) < n:
        s = rng.integers(0, L); out.extend(x[(s + np.arange(BLK)) % L])
    return np.array(out[:n])

def run(n, IR, N):
    hit = 0; days = []; fin = []
    for _ in range(N):
        x = S[rng.integers(0, len(S))]; e = draw(x, n) + IR / np.sqrt(365) * x.std()
        W = 1.0; t_hit = None
        for t, xt in enumerate(e):
            W = min(M, W * (1 + kap * max(xt, -b)))
            if W >= M: t_hit = t + 1; break
        hit += t_hit is not None
        if t_hit: days.append(t_hit)
    return hit / N, (np.median(days) if days else float('nan')), len(days)

print(f"\nM={M:g}, b={b*100:g}%.  columns: promotion probability within the horizon, median day of promotion among promoted\n")
print(f"{'true IR':>8s} | {'181 days':>16s} | {'365 days':>16s} | {'theory 2lnM*365/IR^2 (days)':>28s}")
for IR in (0, 0.5, 1, 2, 3, 5, 10):
    N = 4000
    p1, d1, _ = run(181, IR, N); p2, d2, _ = run(365, IR, N)
    th = 2 * np.log(M) * 365 / IR ** 2 if IR else float('inf')
    print(f"{IR:8.1f} | {p1*100:6.1f}% / {d1:5.0f} d | {p2*100:6.1f}% / {d2:5.0f} d | {th:28.0f}")
print("\n(the IR 0 row is the null on the same noise: the 1/M = 2.0% bound)")

# ---- variant B: the null the guarantee is actually about: the CLIPPED score has mean zero (re-centred after clipping); sigma = std of the raw series
def runc(n, IR, N, sel):
    hit = 0; days = []
    for _ in range(N):
        xc, sg = sel[rng.integers(0, len(sel))]; e = draw(xc, n) + IR / np.sqrt(365) * sg; W = 1.0; th = None
        for t, xt in enumerate(e):
            W = min(M, W * (1 + kap * max(xt, -b)))
            if W >= M: th = t + 1; break
        hit += th is not None
        if th: days.append(th)
    return hit / N, (np.median(days) if days else float('nan'))
sg = np.array([g for _, g in SC]); q = np.quantile(sg, [1/3, 2/3])
groups = {'all': SC, 'low sigma': [r for r in SC if r[1] <= q[0]], 'mid sigma': [r for r in SC if q[0] < r[1] <= q[1]], 'high sigma': [r for r in SC if r[1] > q[1]]}
print(f"\nVariant B: clipped score re-centred to mean zero (the guarantee's null H0), 181 days. daily sigma terciles: <= {q[0]*100:.2f}%, <= {q[1]*100:.2f}%")
print(f"{'group':11s} | " + " | ".join(f"IR {ir:>4}" for ir in (0, 1, 3, 5, 10)))
for g, sel in groups.items():
    row = []
    for ir in (0, 1, 3, 5, 10):
        p, d = runc(181, ir, 3000, sel); row.append(f"{p*100:5.1f}% {d:3.0f}d")
    print(f"{g:11s} | " + " | ".join(row))
print("\nKelly-optimal kappa* = IR/(sqrt(365) sigma) at IR 3 for the three sigma groups vs the hook's kappa = 200:",
      ", ".join(f"{3/(365**.5*np.median([r[1] for r in sel])):.0f}" for g, sel in list(groups.items())[1:]))
