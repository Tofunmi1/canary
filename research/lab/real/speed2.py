import sys, json
import numpy as np
KAPPA=[1,3,10,30,100,300,1000,3000,10000]; M=20.0
def betting(e):
    Ws=np.ones((len(KAPPA),len(e)))
    for a,kp in enumerate(KAPPA):
        w=1.0
        for k,x in enumerate(e):
            w=min(M,w*(1+max(-0.5,min(0.5,kp*x)))); Ws[a,k]=w
    return Ws.mean(0)
def first(c):
    h=np.where(c)[0]; return f"{h[0]+1}d" if len(h) else "-"
for f in sys.argv[1:]:
    J=json.load(open(f)); print(f"== {f}  (bets on rule B, the on-chain daily judge)")
    print(f"{'strategy':16s} {'t-stat':>7s} {'W<0.5':>6s} {'W<0.1':>6s} {'W>=2':>5s} {'W>=20':>6s} {'final W':>8s}")
    for nm,r in J.items():
        e=np.array(r['ruleB']); W=betting(e); t=e.mean()/e.std(ddof=1)*np.sqrt(len(e))
        print(f"{nm:16s} {t:7.2f} {first(W<0.5):>6s} {first(W<0.1):>6s} {first(W>=2):>5s} {first(W>=M*0.999):>6s} {W[-1]:8.2f}")
