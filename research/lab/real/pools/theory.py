"""Numerical checks of the repaired betting-rule guarantees on real epoch-score series.
usage: python3 -I theory.py KEY KAPPA sum_*.json      (KEY = sub | orc_0.005_3600.0 ; kappa = bet size, 1/kappa = epoch-loss bound b)

Rule (valid):   W' = min(M, W * max(0, 1 + kappa * x)),  x = the epoch's excess score vs the twin, weight w = w0 * W.
T2' (loss floor, path-wise): scored P&L  S_T = sum_t w0 W_{t-1} x_t  satisfies
        S_T >= -(w0/kappa) * (1 + sum_t W_{t-1} * kappa * (-x_t - 1/kappa)^+)
    i.e. a lifetime scored loss of at most w0/kappa, plus the part of any single-epoch loss that exceeded b = 1/kappa.
    Proof: with delta_t = max(0, -W_{t-1}(1 + kappa x_t)) >= 0 (floor correction) and the cap only lowering W, summing
    kappa W_{t-1} x_t = W_t - W_{t-1} - delta_t (cap case: <=)  gives kappa S_T >= W_T - W_0 - sum delta_t >= -W_0 - sum delta_t,
    and delta_t <= W_{t-1}(kappa(-x_t) - 1)^+.
T3' (no false promotion, no gap): if E[x_t | past] <= 0 (no skill) and x_t >= -1/kappa a.s., then W is a nonnegative supermartingale, so
        P(sup_t W_t >= M) <= W_0 / M.                                      (Ville)
T3'' (with gaps): if losses beyond b = 1/kappa are possible, the floor makes E[factor] = 1 + delta with
        delta = kappa * E[(-x - b)^+]  and  P(sup_{t<=n} W_t >= M) <= (1 + delta)^n / M,  often vacuous.
    "1/M + P(gap)" is NOT a bound: conditioning on no gap raises the mean of x, so a strategy that earns pennies and gives them back
    in rare large losses is promoted far more often than 1/M before its first gap (bootstrap: 70% vs 5%).
The old clipped rule s = clip(x/b, -1, 1) is NOT covered: for skewed x (many small gains, rare large losses) the clip makes
    the bet wager on the sign of x, which has positive drift even when E[x] = 0.
Bootstrap: resample the strategy's own epoch scores iid after removing their mean (E[x] = 0, same skew), count paths whose wealth
    ever reaches M."""
import sys, json
import numpy as np
key, KAP = sys.argv[1], float(sys.argv[2]); files = [f for f in sys.argv[3:]]
M = 20.0; NB = 3000; rng = np.random.default_rng(7)

def run_valid(x, kp, cap=M):
    W = 1.0; S = 0.0; minS = 0.0; extra = 0.0; mx = 1.0
    for v in x:
        S += W * v; minS = min(minS, S)
        extra += W * max(0.0, -kp * v - 1.0)           # kappa * W * (-x - 1/kappa)^+  = floor-correction bound
        W = min(cap, W * max(0.0, 1 + kp * v)); mx = max(mx, W)
    return minS, extra, mx
def hit_rate(x, kp, clipped, b=None):
    n = len(x); xs = rng.choice(x - x.mean(), size=(NB, n), replace=True)
    if clipped: f = kp * np.clip(xs, -b, b)           # clip(x/b,-1,1) * (kappa b)
    else: f = kp * xs
    W = np.ones(NB); hit = np.zeros(NB, bool)
    for t in range(n):
        W = np.minimum(M, W * np.maximum(0.0, 1 + f[:, t])); hit |= W >= M * 0.999
    return hit.mean(), (xs < -1 / kp).any(axis=1).mean()
rows = []; bad_floor = 0; tot = 0; viol_valid = 0; viol_clip = 0; viol2 = 0; vacuous = 0; nogap = 0; nogap_max = 0.0
print(f"key {key}, kappa {KAP:g} (b = 1/kappa = {100/KAP:.2f}% per epoch), M {M:g}; {NB} bootstrap paths per series\n")
print(f"{'pool':14s} {'strategy':14s} {'n':>4s} {'worst x%':>9s} {'epochs x<-b':>11s} | {'min S':>9s} {'bound':>9s} {'ok':>3s} | {'P(hit) valid':>12s} {'P(hit) clipped':>14s} {'P(gap)':>7s}")
for f in sorted(files):
    d = json.load(open(f)); tag = f.split('sum_')[-1][:-5]
    for nm, v in d['strategies'].items():
        x = np.array(v['sub'] if key == 'sub' else v[key]['d']); x = x[np.isfinite(x)]
        if len(x) < 30 or x.std() == 0: continue
        minS, extra, mx = run_valid(x, KAP); bound = -(1 + extra) / KAP
        ok = minS >= bound - 1e-12; tot += 1; bad_floor += (not ok)
        ph, pg = hit_rate(x, KAP, False); pc, _ = hit_rate(x, KAP, True, 1 / KAP)
        gap = (x < -1 / KAP).sum()
        xd = x - x.mean(); delta = KAP * np.mean(np.maximum(0.0, -xd - 1 / KAP)); b2 = min(1.0, (1 + delta) ** len(x) / M)
        if gap == 0:
            nogap += 1; nogap_max = max(nogap_max, ph)
            viol_valid += (ph > 1 / M + 0.015)
        viol2 += (ph > b2 + 0.015); vacuous += (b2 >= 1.0)
        viol_clip += (pc > 1 / M + 0.015 and gap == 0)
        rows.append((tag, nm, len(x), x.min() * 100, gap, minS, bound, ok, ph, pc, pg))
for r in sorted(rows, key=lambda r: -(r[9] - r[8]))[:14]:
    tag, nm, n, w, gap, minS, bound, ok, ph, pc, pg = r
    print(f"{tag:14s} {nm:14s} {n:4d} {w:9.2f} {gap:11d} | {minS:9.4f} {bound:9.4f} {'yes' if ok else 'NO':>3s} | {ph:12.3f} {pc:14.3f} {pg:7.3f}")
print(f"\n{tot} series")
print(f"  T2' floor held on {tot - bad_floor}/{tot}")
print(f"  T3' (series where no epoch loses more than b: {nogap}): valid rule P(hit M) exceeded 1/M + 1.5pt in {viol_valid}; the largest was {nogap_max:.3f} (1/M = {1/M:.3f})")
print(f"  T3'' bound (1 + delta)^n / M: violated in {viol2}/{tot}; vacuous (>= 1) in {vacuous}/{tot}")
ph_all = [r[8] for r in rows]; gaps = [r[4] for r in rows]
print(f"  series with at least one epoch worse than -b: {sum(g > 0 for g in gaps)}/{tot}; median P(hit M) for those {np.median([p for p, g in zip(ph_all, gaps) if g > 0]) if any(g > 0 for g in gaps) else float('nan'):.3f}, for the others {np.median([p for p, g in zip(ph_all, gaps) if g == 0]) if any(g == 0 for g in gaps) else float('nan'):.3f}")
