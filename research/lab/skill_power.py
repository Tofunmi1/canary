#!/usr/bin/env python3
"""How many epochs until an on-chain QLIKE score separates a skilled vol forecaster from the on-chain EWMA benchmark?
Daily-epoch stochastic vol: ln sig_t AR(1). RV_t measured on-chain with n samples/epoch (rel. noise sqrt(2/n)).
Benchmark = EWMA(lambda) of past RV (computable free in the hook). Curator forecast = true sig * exp(eps), eps~N(0,s^2).
QLIKE(RV, f) = RV/f - ln(RV/f) - 1   (f = forecast variance; proper for variance forecasts, Patton 2011).
Skill = QLIKE_bench - QLIKE_curator; we ask epochs for one-sided t>2 and also P(false 'skill' for a zero-skill curator).
"""
import math, random, statistics as st
def sim(seed, T, s, n=360, phi=0.97, eta=0.2, lam=0.94, mu=math.log(0.03), skilled=True):
    r = random.Random(seed); ls = mu; ewma = math.exp(2*mu); diffs=[]
    for _ in range(T):
        ls = mu + phi*(ls-mu) + eta*r.gauss(0,1)
        var = math.exp(2*ls)
        # RV from n samples: chi-square scaled
        rv = var*sum(r.gauss(0,1)**2 for _ in range(n))/n
        bench = ewma
        if skilled: cur = var*math.exp(2*s*r.gauss(0,1))      # knows truth up to noise s
        else:       cur = bench*math.exp(2*s*r.gauss(0,1))    # no information: noisy copy of benchmark
        ql = lambda f: rv/f - math.log(rv/f) - 1
        diffs.append(ql(bench) - ql(cur))
        ewma = lam*ewma + (1-lam)*rv
    m = st.mean(diffs); sd = st.pstdev(diffs) or 1e-12
    return m/(sd/math.sqrt(T))
print("epochs to cross t>2 (median over 200 runs), skilled forecaster with log-error s vs EWMA benchmark")
for s in (0.05, 0.10, 0.20, 0.30):
    res=[]
    for seed in range(200):
        for T in (10,20,40,80,160,320):
            if sim(seed,T,s)>2: res.append(T); break
        else: res.append(999)
    res.sort(); print(f"  s={s:.2f}: median {res[100]:>4} epochs;  70th pct {res[140]:>4}")
print("false-positive rate: zero-information curator (noisy EWMA copy) declared 'skilled' (t>2) after T epochs")
for T in (20,80,320):
    fp = sum(sim(seed,T,0.2,skilled=False)>2 for seed in range(400))/400
    print(f"  T={T}: {fp:.3f}")
