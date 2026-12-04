"""Build-time research, 2026-11-25 (part 2): how long should a scored epoch be, and how many epochs at the cap before promotion?
usage: python3 -I epochs_research.py   (same real noise as poscontrol.py: daily 'sub' excess series of every candidate above the revenue floor)
Part 1 (aggregated epochs, L days) is a direct re-test on the real series.
Part 2 (finer epochs, k per day) is a SENSITIVITY test: the replays store daily excess only, so a day is split into k steps that sum to it,
  with zero-sum 'bridge' noise of relative size rho (rho=0: equal steps; rho=1: intraday noise as large as one day's own sigma / sqrt(k)).
Part 3 (promotion streak): require m consecutive epochs at the cap.
Nulls: A = raw score re-centred (clip's price visible), B = clipped score re-centred (the guarantee's null)."""
import json, glob, math, numpy as np
rng = np.random.default_rng(2511)
b = 0.005; kap = 1 / b; M = 50.0; T = 181; BLK = 5; N = 2500
FLOOR_SW, FLOOR_USD = 100, 1000
S = []; SIG = []; SF = []
for f in sorted(glob.glob('sum_*_v2.json')):
    d = json.load(open(f))
    if d['swaps_per_day'] < FLOOR_SW or d['fees_usd_per_day'] < FLOOR_USD: continue
    for k, v in d['strategies'].items():
        if k == 'full' or 'sub' not in v: continue
        x = np.nan_to_num(np.array(v['sub'], float))
        if len(x) > 60 and x.std() > 0:
            S.append(x - x.mean()); SIG.append(x.std())
            ok = [a for a in v if a.startswith('orcF_')] and [a for a in v if a.startswith('orcO_')]
            if ok:
                xf = np.minimum(np.nan_to_num(np.array(v[[a for a in v if a.startswith('orcF_')][0]]['d'], float)), np.nan_to_num(np.array(v[[a for a in v if a.startswith('orcO_')][0]]['d'], float)))
                SF.append(xf - xf.mean() if xf.std() > 0 else None)
            else: SF.append(None)
SIG = np.array(SIG); print(f"{len(S)} real noise series")

def daily_paths(series, n=N):
    idx = rng.integers(0, len(series), n); P = np.empty((n, T))
    for j, i in enumerate(idx):
        x = series[i]; Lx = len(x); p = []
        while len(p) < T: s = rng.integers(0, Lx); p.extend(x[(s + np.arange(BLK)) % Lx])
        P[j] = p[:T]
    return idx, P

def run(E, mus=None, centre=None, m_hold=1):
    """E: (n, steps) per-epoch score BEFORE clipping, mean-zero raw. variant given by 'centre' (None = A: clip inside; array(n,) = B: clip then subtract that mean)
    returns first-promotion step (inf if none) for each path. mus: (n,) per-step injection."""
    n, st = E.shape; W = np.ones(n); streak = np.zeros(n, int); hit = np.full(n, np.inf)
    for t in range(st):
        x = E[:, t]
        if centre is None: xs = np.maximum(x + mus, -b)
        else: xs = np.maximum(x, -b) - centre + mus
        W = np.minimum(M, W * (1 + kap * xs))
        at = W >= M - 1e-12
        streak = np.where(at, streak + 1, 0)
        newly = (streak >= m_hold) & np.isinf(hit); hit[newly] = t + 1
    return hit

def report(hits_by_ir, step_days, label):
    row = []
    for IR, h in hits_by_ir:
        ok = np.isfinite(h); p = ok.mean() * 100; med = np.median(h[ok]) * step_days if ok.any() else float('nan')
        row.append(f"{p:5.1f}% {med:4.0f}d")
    print(f"{label:34s} | " + " | ".join(row))

IRS = (0, 1, 3, 5, 10)
head = f"{'':34s} | " + " | ".join(f"IR {ir:>2d}      " for ir in IRS)

# ------------------------------------------------------------------ part 1: aggregated epochs
print("\n=== Part 1. Epoch = L days (aggregated from the real daily series), clip b=0.5% applied per epoch, 181 days ===")
for var in ('A', 'B'):
    print(f"\nnull {var} ({'raw score re-centred' if var=='A' else 'clipped score re-centred'})   promotion probability within 181 days / median day among promoted")
    print(head)
    for L in (1, 2, 3, 7):
        idx, P = daily_paths(S); n_ep = T // L
        E = P[:, :n_ep * L].reshape(len(P), n_ep, L).sum(2)
        # per-series clipped mean at epoch level, from all circular windows of the series
        mL = {}
        if var == 'B':
            for i in set(idx):
                x = S[i]; xx = np.concatenate([x, x[:L]]); cs = np.convolve(xx, np.ones(L), 'valid')[:len(x)]
                mL[i] = np.maximum(cs, -b).mean()
        cen = np.array([mL[i] for i in idx]) if var == 'B' else None
        res = []
        for IR in IRS:
            mus = IR / math.sqrt(365) * SIG[idx] * L
            res.append((IR, run(E, mus, cen)))
        report(res, L, f"L = {L} day(s)  ({n_ep} epochs)")

# ------------------------------------------------------------------ part 2: finer epochs, synthetic split
print("\n=== Part 2. Finer epochs: each day split into k steps (sensitivity, NOT measured), clip b=0.5% per step, 181 days ===")
for var in ('A', 'B'):
    for rho in (0.0, 1.0):
        print(f"\nnull {var}, intraday noise rho = {rho:g}")
        print(head)
        for k in (1, 4, 8, 30):
            idx, P = daily_paths(S, 2000)
            n = len(P)
            base = np.repeat(P[:, :, None] / k, k, axis=2)
            if rho > 0:
                xi = rng.standard_normal((n, T, k)); xi -= xi.mean(2, keepdims=True)
                base = base + xi * (rho * SIG[idx])[:, None, None] / math.sqrt(k)
            E = base.reshape(n, T * k)
            cen = None
            if var == 'B':
                m = np.maximum(E, -b).mean(1)       # per-path clipped mean (path-specific calibration, a slight in-sample favour to the null)
                cen = m
            res = []
            for IR in IRS:
                mus = IR / math.sqrt(365) * SIG[idx] / k
                res.append((IR, run(E, mus, cen)))
            report(res, 1.0 / k, f"k = {k:2d} steps/day ({T*k} epochs)")

# ------------------------------------------------------------------ part 3: promotion streak
print("\n=== Part 3. Promotion needs m consecutive epochs (days) with wealth at the cap, 181 days, daily epochs ===")
for var in ('A', 'B'):
    print(f"\nnull {var}")
    print(head)
    idx, P = daily_paths(S)
    cen = None
    if var == 'B':
        cen = np.array([np.maximum(S[i], -b).mean() for i in idx])
    for m in (1, 3, 5, 10, 20):
        res = []
        for IR in IRS:
            mus = IR / math.sqrt(365) * SIG[idx]
            res.append((IR, run(P, mus, cen, m_hold=m)))
        report(res, 1, f"streak m = {m:2d} epochs at the cap")
print("\nDone.")
