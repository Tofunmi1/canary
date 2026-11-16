#!/usr/bin/env python3
"""Curator-quoted pool vs passive concentrated pool: how much does quote latency matter?
Unified float model. A venue = (mid p, half-spread/fee h, impact slope s). LP edge is measured vs the true external price at trade time.
 trader buys token0 at p(1+h+s*x) on a fill of size x (fraction of capital K); arb trades until marginal price = ext (derived: LP edge = -p*(u-h)^2/(2s)).
 Passive pool: p moves only through trades. Curator pool: each block the curator RESETS p to ext observed `a` seconds before the arb trades (information age).
Per block (T=12s): noise trades -> [curator requote] -> arb at block end with the true external price.
Not modelled: flow routing elasticity, inventory limits, informed non-arb flow, builder games. Isolated venues, same noise volume."""
import math, random, statistics as st
T = 12.0; BLOCKS_PER_DAY = 7200
def sim(seed, venue, sig_ann, h, s, a=None, days=3, noise_turn=3.0, K=1.0):
    rnd = random.Random(seed)
    sig_s = sig_ann / math.sqrt(365*24*3600)
    p = ext = 1.0
    edge = 0.0
    n_blocks = days * BLOCKS_PER_DAY
    # flow routes to the cheaper venue: volume multiplier falls fast above a 5bp market price, rises (capped 3x) below it
    m_flow = min(3.0, math.exp(-(h - 5e-4)/3e-4))
    qn_total = noise_turn * m_flow / BLOCKS_PER_DAY
    for _ in range(n_blocks):
        ext_start = ext
        # noise: ~4 trades per block, random sign, size qn_total/4 each (fraction of K)
        for _ in range(4):
            q = qn_total/4
            sg = 1 if rnd.random() < 0.5 else -1
            pexec = p*(1 + sg*(h + s*q/2))
            edge += sg*(pexec - ext_start)*q          # LP receives pexec for token0 sold (buy) / pays for bought (sell)
            p *= (1 + sg*s*q)
        # ext path over the block
        pre = math.sqrt(T-(a or 0))*sig_s*rnd.gauss(0,1) if venue == "curator" else 0.0
        ext_mid = ext_start*math.exp(pre - 0.5*sig_s**2*(T-(a or 0)))
        tail = math.sqrt((a if venue=="curator" else T))*sig_s*rnd.gauss(0,1)
        if venue == "curator":
            ext = ext_mid*math.exp(tail - 0.5*sig_s**2*a)
            p = ext_mid                                  # requote with info age a
        else:
            ext = ext_start*math.exp(tail - 0.5*sig_s**2*T)
        u = ext/p - 1
        if u > h:
            edge += -p*(u-h)**2/(2*s); p = p*(1+u-h)
        elif u < -h:
            edge += -p*(-u-h)**2/(2*s); p = p*(1+u+h)
    return edge/days*1e4             # bp of K per day
def best_over(venue, sig_ann, hs, ss, a=None, seeds=(1,2)):
    best=None
    for h in hs:
        for s in ss:
            v=[sim(sd, venue, sig_ann, h, s, a) for sd in seeds]
            m=st.mean(v)
            if best is None or m>best[0]: best=(m,h,s)
    return best
if __name__ == "__main__":
    hs=[x*1e-4 for x in (0.25,0.5,1,2,3,5,8,12)]
    ss=[0.05,0.1,0.3]
    for sig in (0.5, 1.0):
        print(f"\n=== external vol {int(sig*100)}% annual; noise turnover 3x capital/day; edge in bp of capital per day (higher = better for LPs) ===")
        c=best_over("passive", sig, hs, ss)          # passive pool with BEST fixed fee and its depth slope s (generous baseline)
        c5=st.mean([sim(sd,"passive",sig,5e-4,0.1) for sd in (1,2)])
        print(f"passive pool, 5bp fee, s=0.10 : {c5:8.2f}")
        print(f"passive pool, BEST fixed fee  : {c[0]:8.2f}   (fee {c[1]*1e4:.2f}bp, slope {c[2]})")
        print("curator-quoted pool, best spread/slope per info age a (seconds of information age at arb time):")
        for a in (0.2,0.5,1,3,6,12):
            b=best_over("curator", sig, hs, ss, a=a)
            print(f"   a={a:>4}s : {b[0]:8.2f}   (h {b[1]*1e4:.2f}bp, slope {b[2]})   vs best passive: {b[0]-c[0]:+7.2f} bp/day")
    print("\nGas drag of one quote update per block, bp of capital per day = 7200 * cost / capital:")
    for K in (2e6, 20e6):
        for lab,cost in (("Ethereum L1 ~$0.15/update",0.15),("L2 ~$0.002/update",0.002)):
            print(f"   capital ${K/1e6:.0f}M, {lab}: {7200*cost/K*1e4:6.2f} bp/day")
