import json, math
import numpy as np
KAPPA=[1,3,10,30,100,300,1000,3000,10000]; M=20.0
def paths(e, cap_each):
    Ws=np.ones((len(KAPPA),len(e)))
    for a,kp in enumerate(KAPPA):
        w=1.0
        for k,x in enumerate(e):
            w=w*(1+max(-0.5,min(0.5,kp*x)))
            if cap_each: w=min(M,w)
            Ws[a,k]=w
    return Ws
def first(W):
    h=np.where(W>=M*0.999)[0]; return h[0]+1 if len(h) else None
print("days to reach the cap (20x), betting on rule B daily scores")
print(f"{'pool / strategy':28s} {'IR/yr':>6s} {'theory':>7s} {'best bet size':>13s} {'mixture, cap combined':>22s} {'mixture, cap each (old)':>24s}")
for f,lab in (('j_stable7.json','stable7'),('j_stable8.json','stable8'),('j_eth.json','eth')):
    J=json.load(open(f))
    for nm,r in J.items():
        e=np.array(r['ruleB']); ir_d=e.mean()/e.std(ddof=1); ir_a=ir_d*math.sqrt(365)
        th = (2*math.log(M)/ir_d**2) if ir_d>0 else None
        U=paths(e,False); C=paths(e,True)
        best=min([d for d in (first(U[a]) for a in range(len(KAPPA))) if d] or [None]) if any(first(U[a]) for a in range(len(KAPPA))) else None
        mix=first(U.mean(0)); old=first(C.mean(0))
        if lab!='eth' and not nm.startswith('static') and ir_d<0: continue
        fmt=lambda d: f"{d}d" if d else "never"
        print(f"{lab+' '+nm:28s} {ir_a:6.1f} {fmt(round(th)) if th else 'never':>7s} {fmt(best):>13s} {fmt(mix):>22s} {fmt(old):>24s}")
print("\ntheory (Kelly, daily epochs): days to 20x = 2 ln20 / IR_day^2 = %.0f / IR_year^2 ; a 9-size mixture adds about ln9/ln20 = +73%%" % (2*math.log(20)*365))
for ir in (0.5,1,2,3,5,10,15):
    t=2*math.log(20)*365/ir**2; print(f"  IR {ir:>4}/yr: best bet {t:7.0f} days ({t/365:5.1f} yr), with mixture about {t*math.log(180)/math.log(20):7.0f} days")
