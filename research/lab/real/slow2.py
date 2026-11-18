import json, math
import numpy as np
KAPPA=[1,3,10,30,100,300,1000,3000,10000]; M=20.0
def mix(e, clip):
    U=np.ones((len(KAPPA),len(e)))
    for a,kp in enumerate(KAPPA):
        w=1.0
        for k,x in enumerate(e):
            f = max(-0.5,min(0.5,kp*x)) if clip else kp*x
            w = w*max(0.0, 1+f); U[a,k]=w
    return U.mean(0)
def first(W, lvl):
    h=np.where(W>=lvl)[0]; return f"{h[0]+1}d" if len(h) else "never"
print(f"{'pool / strategy':26s} {'IR/yr':>6s} {'worst day':>9s} | clipped (current rule): {'2x':>6s} {'20x':>6s} | unclipped (valid): {'2x':>6s} {'20x':>6s} {'final':>9s}")
for f,lab in (('j_stable7.json','stable7'),('j_stable8.json','stable8'),('j_eth.json','eth')):
    J=json.load(open(f))
    for nm,r in J.items():
        e=np.array(r['ruleB']); ir=e.mean()/e.std(ddof=1)*math.sqrt(365)
        if lab!='eth' and not nm.startswith('static'): continue
        c=mix(e,True); u=mix(e,False)
        print(f"{lab+' '+nm:26s} {ir:6.1f} {e.min()*100:8.2f}% | {'':23s}{first(c,2):>6s} {first(c,20):>6s} | {'':18s}{first(u,2):>6s} {first(u,20):>6s} {u[-1]:9.3g}")
