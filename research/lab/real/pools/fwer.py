"""Many candidates, many pools: false promotions and power as the promotion multiple M grows (research prototype).
usage: python3 -I fwer.py KEY sum_*.json        KEY = orc_0.005_3600.0 (oracle judge, daily excess series)

Rule (the judge's): wealth = average over bet sizes kappa in {1,3,10,30,100,300,...} up to env KMAX (default 200: b = 0.5%) of prod(1 + kappa x_t), x = daily excess vs the twin; promotion when wealth >= M.
Null (per pool): remove every strategy's mean, resample the SAME days for all strategies (keeps their correlation and skew), count strategies
whose wealth ever reaches M.  Bonferroni bound = (strategies in the pool) / M.
Power (per pool): the real series: true winners (truth APR > 0, t >= 2) that reach M, and the median day they get there."""
import sys, json, numpy as np
import os
KMAX = float(os.environ.get('KMAX', '200')); KEY = sys.argv[1]; files = sys.argv[2:]
KAP = np.array([k for k in [1., 3., 10., 30., 100., 300., 1000., 3000.] if k <= KMAX]); NB = int(os.environ.get('NB', '1500'))
if os.environ.get('KSET'): KAP = np.array([float(k) for k in os.environ['KSET'].split(',')])   # single bet size (the hook's rule) or any explicit set
rng = np.random.default_rng(11)
MS = [20, 50, 100, 200, 500, 1000]
CS = [float(c) for c in os.environ.get('CS', '1,3,10').split(',') if c]   # extra filter: no epoch worse than -c*b (b = 1/kappa_max) before the hit
BB = 1.0 / KAP.max()
NMIN = int(os.environ.get('NMIN', '0')); fa = {m: 0.0 for m in MS}; fap = {m: 0 for m in MS}; fdays = {m: [] for m in MS}
fh = {(c, m): 0.0 for c in CS for m in MS}; fp = {(c, m): [0, 0] for c in CS for m in MS}; fs = {(c, m): [] for c in CS for m in MS}

def maxwealth(X):                                  # X: (..., n) daily excess -> running mixture wealth, shape (..., n)
    f = 1 + KAP[:, None] * X[..., None, :]        # (..., K, n)
    f = np.maximum(f, 0.0)
    return np.cumprod(f, axis=-1).mean(axis=-2)   # mixture average

rows = []
tot_null = {m: 0.0 for m in MS}; tot_any = {m: [] for m in MS}; tot_bonf = {m: 0.0 for m in MS}
pw_hit = {m: 0 for m in MS}; pw_n = 0; pw_days = {m: [] for m in MS}
print(f"{'pool/window':22s} {'N':>3s} | expected false hits (null) at M = " + " ".join(f"{m:>6d}" for m in MS) + " | P(any hit) " + " ".join(f"{m:>5d}" for m in MS))
for f in sorted(files):
    d = json.load(open(f))
    if 'strategies' not in d: continue
    tag = f.split('sum_')[-1][:-5]; S = d['strategies']
    names = [k for k, v in S.items() if KEY in v and len(v[KEY]['d']) > 30]
    if len(names) < 3: continue
    n = min(len(S[k][KEY]['d']) for k in names)
    X = np.array([np.nan_to_num(np.array(S[k][KEY]['d'][:n], float)) for k in names]) / 100.0 if False else np.array([np.nan_to_num(np.array(S[k][KEY]['d'][:n], float)) for k in names])
    # 'd' is the per-day excess score as a fraction of NAV
    if os.environ.get('CLIPB'): X = np.maximum(X, -float(os.environ['CLIPB']))     # evidence is computed on the score clipped below at -b (the protocol-enforced lower bound); the overshoot is a capital loss, not evidence
    sd = X.std(1); ok = sd > 0; X = X[ok]; nm = [k for k, o in zip(names, ok) if o]
    N = len(nm)
    Xc = X - X.mean(1, keepdims=True)
    idx = rng.integers(0, n, size=(NB, n))
    hits = {m: np.zeros(NB) for m in MS}
    for b0 in range(0, NB, 100):                   # chunks keep memory small
        xs = Xc[:, idx[b0:b0 + 100]]               # (N, chunk, n)
        xs = np.moveaxis(xs, 0, 1)                 # (chunk, N, n)
        W = maxwealth(xs)                          # (chunk, N, n)
        mx = W.max(-1)                             # (chunk, N)
        cm = np.minimum.accumulate(xs, axis=-1); ca = np.cumsum(np.abs(xs) > 1e-6, axis=-1)
        for m in MS:
            H = W >= m; hits[m][b0:b0 + 100] = H.any(-1).sum(1)
            ix = H.argmax(-1); has = H.any(-1); at = np.take_along_axis(cm, ix[..., None], -1)[..., 0]
            for c in CS: fh[(c, m)] += (has & (at >= -c * BB)).sum() / NB
            fa[m] += ((H & (ca >= NMIN)).any(-1)).sum() / NB      # promotion rule: wealth >= M and at least NMIN active epochs, evaluated every epoch
    en = {m: hits[m].mean() for m in MS}; pa = {m: (hits[m] > 0).mean() for m in MS}
    for m in MS: tot_null[m] += en[m]
    for c in CS:
        for m in MS: fs[(c, m)].append(0); tot_any[m].append(pa[m]); tot_bonf[m] += N / m
    # power on the real series
    W = maxwealth(X); WK = os.environ.get('WK')                    # winners defined on this series instead of the hedged truth (e.g. the full-rule score)
    win = [i for i, k in enumerate(nm) if (S[k][WK]['apr'] > 0 and S[k][WK]['t'] >= 2 if WK else S[k]['truth'] > 0 and S[k]['t_truth'] >= 2)]
    pw_n += len(win); loc = {m: 0 for m in MS}
    cmr = np.minimum.accumulate(X, axis=-1); car = np.cumsum(np.abs(X) > 1e-6, axis=-1)
    for i in win:
        for m in MS:
            h = np.where(W[i] >= m)[0]
            if len(h):
                pw_hit[m] += 1; pw_days[m].append(h[0] + 1); loc[m] += 1
                for c in CS: fp[(c, m)][0] += int(cmr[i][h[0]] >= -c * BB)
            hh = np.where((W[i] >= m) & (car[i] >= NMIN))[0]
            if len(hh): fap[m] += 1; fdays[m].append(hh[0] + 1)
            for c in CS: fp[(c, m)][1] += 1 if m == MS[0] else 0
    print(f"{tag:22s} {N:3d} | {'':36s}" + " ".join(f"{en[m]:6.2f}" for m in MS) + " |            " + " ".join(f"{pa[m]:5.2f}" for m in MS) + f"   (winners {len(win)}; reach M=20: {loc[20]}, M=100: {loc[100]})")
print(f"\nsum over {len(tot_any[MS[0]])} pool-windows (each ~181 days):")
print(f"{'M':>6s} {'expected false hits':>20s} {'Bonferroni bound':>17s} {'avg P(any) / pool':>18s} | {'true winners reaching M':>24s} {'median day':>11s}")
for m in MS:
    print(f"{m:6d} {tot_null[m]:20.2f} {tot_bonf[m]:17.2f} {np.mean(tot_any[m]):18.3f} | {pw_hit[m]:3d} of {pw_n:3d} ({100 * pw_hit[m] / max(1, pw_n):4.0f}%) {np.median(pw_days[m]) if pw_days[m] else float('nan'):11.0f}")

nst = sum(1 for _ in range(0)) 
print(f"\nfilter: no epoch worse than -c*b before the hit (b = {BB*100:.2f}%): expected false hits per pool-window sum, and winners kept")
for c in CS:
    print(f"  c = {c:g} (-{c*BB*100:.1f}%): " + "  ".join(f"M={m}: false {fh[(c, m)]:.2f}, winners {fp[(c, m)][0]}" for m in MS))

print(f"\nevidence-mass filter: at least {NMIN} active epochs (|x| > 1e-6) before the hit:  " + "  ".join(f"M={m}: false {fa[m]:.2f}, winners {fap[m]} (median day {np.median(fdays[m]) if fdays[m] else float('nan'):.0f})" for m in MS))
