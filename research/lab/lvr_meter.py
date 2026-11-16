#!/usr/bin/env python3
"""Does an oracle-free on-chain meter track true LVR?  Exact v3 sim + arbitrageur on a GBM external price.

meter = sum over swap steps of  L*(d sqrtP)^2 / sqrtP_start      (LP loss valued at the post-trade pool price)
true  = sum over swap steps of  value_ext(out) - value_ext(in net of fee)  (loss valued at the external price)
theory= sum_blocks L*sigma_b^2*sqrtP/4
"""
import sys, os, math, random
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "../../lab/sim"))
import v3
Q96 = 2**96

def run(seed, sigma_b, fee_pips, blocks=3000, noise=0.0, L_pos=10**18):
    rnd = random.Random(seed)
    sp = 10 if fee_pips == 500 else 60
    pool = v3.Pool(fee_pips, sp, v3.get_sqrt_ratio_at_tick(0))
    lo, hi = -60000//sp*sp, 60000//sp*sp
    pool.mint("bg", lo, hi, 10**19)                 # wide background
    pool.mint("me", -2000//sp*sp, 2000//sp*sp, L_pos)   # our concentrated band (+-~20%)
    f = fee_pips / 1e6
    ext = 1.0
    meter = true = theory = fees = 0.0
    meter_f=[0.0]
    me_lo, me_hi = -2000//sp*sp, 2000//sp*sp
    def px(s): return (s / Q96) ** 2
    def do_swap(zfo, amt, limit_sqrt, ext_price):
        nonlocal meter, true, fees
        tr = []
        pool.swap(zfo, amt, limit_sqrt, trace=tr)
        for t in tr:
            s0, s1 = t["from_sqrt"] / Q96, t["to_sqrt"] / Q96
            if t["L"] == 0: continue
            # our share of this step if our band is active at the step start tick
            tick_mid = v3.get_tick_at_sqrt_ratio((t["from_sqrt"] + t["to_sqrt"]) // 2)
            share = (L_pos / t["L"]) if me_lo <= tick_mid < me_hi else 0.0
            if share == 0: continue
            meter += share * t["L"] / 1e18 * (s1 - s0) ** 2 / s0
            meter_f[0] += share * t["L"] / 1e18 * f * abs(s1 - s0)
            # token flows of whole step, scaled by share. zfo: token0 in, token1 out
            amt_in, amt_out, fee_amt = t["amount_in"] / 1e18, t["amount_out"] / 1e18, t["fee"] / 1e18
            if zfo: val_in, val_out = amt_in * ext_price, amt_out
            else:   val_in, val_out = amt_in, amt_out * ext_price
            true += share * (val_out - val_in)
            fees += share * fee_amt * (ext_price if zfo else 1.0)
    ends=[]
    for b in range(blocks):
        prev_s = pool.sqrt_p / Q96
        z = rnd.gauss(0, 1)
        ext *= math.exp(sigma_b * z - 0.5 * sigma_b ** 2)
        if noise and rnd.random() < 0.5:           # uninformed trade first, random direction
            z0 = rnd.random() < 0.5
            size = int(rnd.expovariate(1 / noise) * 1e18)
            if size > 0: do_swap(z0, size, None, ext)
        p = px(pool.sqrt_p)
        if p < ext * (1 - f):                        # buy token0: push price up to ext*(1-f)
            tgt = int(math.sqrt(ext * (1 - f)) * Q96)
            do_swap(False, 10**27, tgt, ext)
        elif p > ext / (1 - f):                      # sell token0: push price down to ext/(1-f)
            tgt = int(math.sqrt(ext / (1 - f)) * Q96)
            do_swap(True, 10**27, tgt, ext)
        s = pool.sqrt_p / Q96
        ends.append((pool.sqrt_p/Q96, me_lo <= pool.tick < me_hi))
        if me_lo <= pool.tick < me_hi:
            theory += L_pos / 1e18 * sigma_b ** 2 * s / 4
    est={}
    for k in (1,5,20,100):
        tot=0.0
        for i in range(k, len(ends), k):
            (s1,in1),(s0,in0)=ends[i],ends[i-k]
            if in1 and in0:
                r=2*math.log(s1/s0)   # log price return from sqrtP
                tot+= L_pos/1e18 * r*r * ((s1+s0)/2)/4
        est[k]=tot * (blocks/ (len(range(k,len(ends),k))*k))  # no rescale needed; keep raw
        est[k]=tot
    est['meter']=meter; est['fee_term']=meter_f[0]
    return meter, true, theory, fees, est

if __name__ == "__main__":
    print("charge T = sum L*((ds)^2/s + f|ds|) per swap step (pool-internal) vs true LVR vs external price (arb flow only)")
    print(f"{'fee':>5} {'sig':>7} | {'true':>9} {'(ds)^2/s':>9} {'+f|ds|':>9} {'charge/true':>11}")
    for fee in (500, 3000):
        for sig in (0.0005, 0.002):
            m,t,th,fe,est = run(1, sig, fee, blocks=2000, noise=0.0)
            c = est['meter']+est['fee_term']
            print(f"{fee:>5} {sig:>7} | {t:9.6f} {est['meter']:9.6f} {est['fee_term']:9.6f} {c/t:11.3f}")
