#!/usr/bin/env python3
"""Does an on-chain 'carry stop-loss' help an LP?  Exact v3 sim, vol regimes (calm/stormy), noise + arb flow.
Probe band is measured capital-free; policy: be IN the band iff trailing-W-block ledger net (fees - tox) per capital >= 0.
Evaluated on TRUE net (fees - LVR vs external price). Switch cost c bp of capital per entry/exit. Compared with always-in and hindsight-best."""
import sys, os, math, random
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "../../lab/sim"))
import v3
Q96 = 2**96
def series(seed, blocks=6000, fee=500, noise=0.02, regime=500, w=300):
    rnd = random.Random(seed); sp = 10; f = fee/1e6
    pool = v3.Pool(fee, sp, v3.get_sqrt_ratio_at_tick(0)); pool.mint("bg", -60000, 60000, 10**19)
    L = 10**18; lo, hi = -w//sp*sp, w//sp*sp; pool.mint("me", lo, hi, L)
    a0, a1 = v3.amounts_for_liquidity(v3.get_sqrt_ratio_at_tick(0), lo, hi, L); cap = (a0+a1)/1e18
    sa, sb = math.sqrt(1.0001**lo), math.sqrt(1.0001**hi)
    ext = 1.0; last = 1.0; led=[]; tru=[]; prev_fee = 0.0; cur_true = [0.0]
    def swap(zfo, amt, lim, ep):
        tr=[]; pool.swap(zfo, amt, lim, trace=tr)
        for t in tr:
            if t["L"]==0: continue
            mid=v3.get_tick_at_sqrt_ratio((t["from_sqrt"]+t["to_sqrt"])//2)
            if lo<=mid<hi:
                ain,aout=t["amount_in"]/1e18,t["amount_out"]/1e18
                vin,vout=(ain*ep,aout) if zfo else (ain,aout*ep)
                cur_true[0]+= (L/t["L"])*(vout-vin)
    for b in range(blocks):
        sig = 0.0003 if (b//regime)%2==0 else 0.003
        ext *= math.exp(sig*rnd.gauss(0,1)-0.5*sig*sig)
        if rnd.random()<0.7:
            sz=int(rnd.expovariate(1/noise)*1e18)
            if sz>0: swap(rnd.random()<0.5, sz, None, ext)
        p=(pool.sqrt_p/Q96)**2
        if p<ext*(1-f): swap(False,10**27,int(math.sqrt(ext*(1-f))*Q96),ext)
        elif p>ext/(1-f): swap(True,10**27,int(math.sqrt(ext/(1-f))*Q96),ext)
        s1=pool.sqrt_p/Q96; c1,c0=min(max(s1,sa),sb),min(max(last,sa),sb); d=c1-c0
        tox=(L/1e18)*(d*d/max(c0,1e-12)+f*abs(d)); last=s1
        pool.modify_position("me",lo,hi,0); o0,o1=pool.positions[("me",lo,hi)][3:5]
        fees_now=o1/1e18+o0/1e18*ext; fb=fees_now-prev_fee; prev_fee=fees_now
        led.append((fb-tox)/cap); tru.append((fb-cur_true[0])/cap); cur_true[0]=0.0
    return led, tru
def evaluate(led, tru, W=100, c=0.0005):
    n=len(led); tot_all=sum(tru); tot=0.0; inn=True; sw=0
    win=[0.0]*0; 
    for i in range(n):
        past=sum(led[max(0,i-W):i]) if i>0 else 0.0
        want = past>=0 if i>=W else True
        if want!=inn: tot-=c; sw+=1; inn=want
        if inn: tot+=tru[i]
    # hindsight: be in exactly when the next-regime net is positive (upper bound, free)
    hind=sum(max(0.0,t) for t in tru)
    return tot_all, tot, sw, hind
if __name__=="__main__":
    print("true net per capital over run, in basis points.  policy = trailing-100-block ledger >= 0, switch cost 5bp")
    print(f"{'seed':>4} | {'always-in':>9} {'stop-loss':>9} {'switches':>8} | {'hindsight(per-block, free)':>26}")
    A=S=0.0; wins=0
    for seed in range(6):
        led,tru=series(seed); a,s,sw,h=evaluate(led,tru)
        A+=a;S+=s;wins+= s>a
        print(f"{seed:>4} | {a*1e4:9.1f} {s*1e4:9.1f} {sw:8d} | {h*1e4:26.1f}")
    print(f"mean always-in {A/6*1e4:.1f}bp  stop-loss {S/6*1e4:.1f}bp   stop-loss better in {wins}/6")
