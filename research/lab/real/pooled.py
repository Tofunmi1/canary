"""Pooled evidence: the same strategy run on two pools, one bet per day on the average of its two daily excess scores.
usage: python3 -I pooled.py j_poolA.json j_poolB.json
Valid as a test of 'no edge on either pool' (the average of two zero-mean scores is zero-mean); it is faster when the
two pools' noise is not perfectly correlated, because averaging cuts the variance the bet has to survive."""
import sys, json
import numpy as np
A = json.load(open(sys.argv[1])); B = json.load(open(sys.argv[2]))
KAPPA = [1, 3, 10, 30, 100, 300, 1000, 3000, 10000, 30000]; M = 20.0
def betting(e):
    Ws = np.ones((len(KAPPA), len(e)))
    for a, kp in enumerate(KAPPA):
        w = 1.0
        for k, x in enumerate(e):
            w = min(M, w * (1 + max(-0.5, min(0.5, kp * x)))); Ws[a, k] = w
    return Ws.mean(0)
def hit(W):
    h = np.where(W >= M * 0.999)[0]; return f"{h[0]+1}d" if len(h) else "-"
print(f"{'strategy':16s} {'pool A':>16s} {'pool B':>16s} {'pooled':>16s} | corr(A,B) daily  t-stat A  B  pooled")
for nm in A:
    if nm not in B: continue
    a = np.array(A[nm]['truth']); b = np.array(B[nm]['truth']); n = min(len(a), len(b)); a, b = a[:n], b[:n]
    m = (a + b) / 2
    Wa, Wb, Wm = betting(a), betting(b), betting(m)
    t = lambda x: x.mean() / x.std(ddof=1) * np.sqrt(len(x))
    print(f"{nm:16s} {hit(Wa):>6s} W={Wa[-1]:7.2f} {hit(Wb):>6s} W={Wb[-1]:7.2f} {hit(Wm):>6s} W={Wm[-1]:7.2f} | {np.corrcoef(a, b)[0,1]:6.2f}      {t(a):6.2f} {t(b):5.2f} {t(m):6.2f}")
