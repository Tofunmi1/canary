"""How fast can capital ramp, and what does speed cost in false positives? (research prototype) usage: python3 -I fasttiers.py
Same noise as poscontrol.py (440 real series, CLIPPED score re-centred to mean zero = the guarantee's null), rule W <- min(Mcap, W(1+kappa max(x,-b))), b=0.5%, kappa=200.
Tiers = wealth levels W >= T (capital weight = w0 * W, so W=5 is 5% of the pool before the stress cap). For each true IR: P(reach tier within d days)."""
import json, glob, numpy as np
b = 0.005; kap = 200; MC = 50.0; BLK = 5; rng = np.random.default_rng(33)
SC = []
for f in sorted(glob.glob('sum_*_v2.json')):
    d = json.load(open(f))
    if d['swaps_per_day'] < 100 or d['fees_usd_per_day'] < 1000: continue
    for k, v in d['strategies'].items():
        if k == 'full' or 'sub' not in v: continue
        x = np.nan_to_num(np.array(v['sub'], float))
        if len(x) > 60 and x.std() > 0: xc = np.maximum(x, -b); SC.append((xc - xc.mean(), x.std()))
def draw(x, n):
    out = []
    while len(out) < n: s = rng.integers(0, len(x)); out.extend(x[(s + np.arange(BLK)) % len(x)])
    return np.array(out[:n])
TIERS = (2, 5, 10, 50); DAYS = (7, 14, 30, 181); N = 3000
print(f"{len(SC)} series. cell = % of runs that reach the tier by that day (first crossing, cap 50)\n")
for IR in (0, 3, 10, 20, 40):
    first = {T: [] for T in TIERS}
    for _ in range(N):
        xc, sg = SC[rng.integers(0, len(SC))]; e = draw(xc, 181) + IR / np.sqrt(365) * sg; W = 1.0; ft = {}
        for t, xt in enumerate(e, 1):
            W = min(MC, W * (1 + kap * max(xt, -b)))
            for T in TIERS:
                if W >= T and T not in ft: ft[T] = t
        for T in TIERS: first[T].append(ft.get(T, 999))
    print(f"true IR {IR}:  " + "   ".join(f"W>={T}: " + "/".join(f"{100*np.mean(np.array(first[T])<=d):4.1f}" for d in DAYS) for T in TIERS))
print("\ncolumns inside each cell: by day 7 / 14 / 30 / 181")
