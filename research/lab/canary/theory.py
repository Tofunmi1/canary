import random, math, statistics as st
def clip(x,a,b): return max(a,min(b,x))
def path(kind,K,rng,mu=0.0,sd=0.3):
    s=[];prev=0.0;vol=sd
    for k in range(K):
        if kind=='iid_uniform': x=rng.uniform(-1,1)
        elif kind=='skewed0':   x=0.9 if rng.random()<0.3 else -0.9*0.3/0.7
        elif kind=='garch0':
            vol=clip(0.05+0.6*abs(prev)+0.3*vol,0.05,1.0); x=clip(vol*rng.gauss(0,1),-1,1)   # martingale difference, vol clustering
        elif kind=='ar1_momentum': x=clip(0.35*prev+rng.gauss(0,0.3),-1,1)                    # violates H0 (predictable)
        elif kind=='neg_mean':  x=clip(rng.gauss(-0.05,0.3),-1,1)
        elif kind=='edge':      x=clip(rng.gauss(mu,sd),-1,1)
        s.append(x); prev=x
    return s
def sim(kind,K,N,lam=0.5,M=20,seed=1,**kw):
    rng=random.Random(seed); promo=0; supm=[]; floor=1e9; idmax=0.0
    for _ in range(N):
        s=path(kind,K,rng,**kw)
        W=1.0; sup=1.0; G=0.0; hit=False; Wu=1.0
        for x in s:
            G+=Wu*x; Wu*=(1+lam*x)               # uncapped wealth for the identity check
            idmax=max(idmax,abs(G-(Wu-1)/lam))   # sum w_k s_k == (W_K-1)/lam   (pathwise)
            floor=min(floor,G)
            if not hit:
                W*=(1+lam*x); sup=max(sup,W)
                if W>=M: hit=True; sup=M
        promo+=hit; supm.append(min(sup,M))
    return promo/N, st.mean(supm), floor, idmax
print(f"lambda=0.5, M=20: Ville bound P(promote)<=1/M=5.0 pct;  E[min(supW,M)]<=1+ln M={1+math.log(20):.2f};  floor of cumulative scored gain >= -1/lambda=-2.0")
print("null kind        K     P(promote)  E[min sup W]  min cum gain   max|identity err|")
for kind in ('iid_uniform','skewed0','garch0','neg_mean','ar1_momentum'):
    for K in (250,1000):
        p,e,f,i=sim(kind,K,3000)
        print(f"{kind:15s} {K:5d}   {p*100:6.2f}%     {e:6.3f}      {f:7.3f}        {i:.2e}")
print("\nSpeed limit (Kelly): s~N(mu,sd) clipped, lambda*=mu/sd^2 (cap 1), time to reach M=20")
print("mu/sd (per-epoch IR)  annualised IR(daily epochs)  median epochs   theory ln(M)/(mu^2/2sd^2)")
for ir in (0.05,0.1,0.2,0.3):
    sd=0.3; mu=ir*sd; lam=min(1.0,mu/sd**2)
    rng=random.Random(5); ts=[]
    for _ in range(1500):
        W=1.0;t=0
        while W<20 and t<20000:
            x=clip(rng.gauss(mu,sd),-1,1); W*=(1+lam*x); t+=1
        ts.append(t)
    g=mu**2/(2*sd**2)
    print(f"{ir:5.2f}                 {ir*math.sqrt(365):5.2f}                       {st.median(ts):8.0f}        {math.log(20)/g:8.0f}")
