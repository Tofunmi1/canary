#!/usr/bin/env python3
"""Does the pool-internal ledger rank band-curators like the TRUE (external-price) P&L?  Exact v3 sim.
Bands (equal L each) of several widths on one pool; vol regimes switch; arb + net-zero noise round trips each block.
true_net  = fees(token1-equiv) - LVR vs external price      (needs external price: only the test has it)
ledger_net= fees - sum_blocks L*((ds_band)^2/s + f|ds_band|)  (ds_band = block-close move clipped to band; pool-internal only)
"""
import sys, os, math, random
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "../../lab/sim"))
import v3
Q96 = 2**96
WIDTHS = (100, 300, 1000, 3000)          # half-widths in ticks
def px(s): return (s/Q96)**2
def run(seed, blocks=4000, fee=500, noise=0.4, regime=400):
    rnd = random.Random(seed); sp = 10; f = fee/1e6
    pool = v3.Pool(fee, sp, v3.get_sqrt_ratio_at_tick(0))
    pool.mint("bg", -60000, 60000, 10**19)
    L = 10**18; band = {}
    for w in WIDTHS:
        lo, hi = -w//sp*sp, w//sp*sp; band[w] = (lo, hi); pool.mint(f"b{w}", lo, hi, L)
    ext = 1.0
    true = {w: 0.0 for w in WIDTHS}; ledger_tox = {w: 0.0 for w in WIDTHS}
    last_close = pool.sqrt_p/Q96
    def swap(zfo, amt, lim, ext_price):
        tr = []; pool.swap(zfo, amt, lim, trace=tr)
        for t in tr:
            if t["L"] == 0: continue
            mid = v3.get_tick_at_sqrt_ratio((t["from_sqrt"]+t["to_sqrt"])//2)
            ain, aout = t["amount_in"]/1e18, t["amount_out"]/1e18
            vin, vout = (ain*ext_price, aout) if zfo else (ain, aout*ext_price)
            for w,(lo,hi) in band.items():
                if lo <= mid < hi: true[w] += (L/t["L"])*(vout-vin)
    for b in range(blocks):
        sig = 0.0003 if (b//regime) % 2 == 0 else 0.003
        ext *= math.exp(sig*rnd.gauss(0,1) - 0.5*sig*sig)
        if rnd.random() < 0.7:                                  # noise round trip inside block (nets ~zero displacement)
            sz = int(rnd.expovariate(1/noise)*1e18); d = rnd.random() < 0.5
            if sz > 0:
                swap(d, sz, None, ext); 
        p = px(pool.sqrt_p)
        if p < ext*(1-f):   swap(False, 10**27, int(math.sqrt(ext*(1-f))*Q96), ext)
        elif p > ext/(1-f): swap(True,  10**27, int(math.sqrt(ext/(1-f))*Q96), ext)
        s1 = pool.sqrt_p/Q96; s0 = last_close
        for w,(lo,hi) in band.items():
            sa, sb = math.sqrt(1.0001**lo), math.sqrt(1.0001**hi)
            c1, c0 = min(max(s1,sa),sb), min(max(s0,sa),sb); d = c1-c0
            ledger_tox[w] += (L/1e18)*(d*d/ max(c0,1e-12) + f*abs(d))
        last_close = s1
    out = {}
    for w,(lo,hi) in band.items():
        pool.modify_position(f"b{w}", lo, hi, 0)
        o0, o1 = pool.positions[(f"b{w}", lo, hi)][3:5]
        fees = o1/1e18 + o0/1e18*ext
        a0, a1 = v3.amounts_for_liquidity(v3.get_sqrt_ratio_at_tick(0), lo, hi, L)
        cap = a1/1e18 + a0/1e18                                  # price 1 at start
        out[w] = dict(cap=cap, fees=fees, true=(fees-true[w]), led=(fees-ledger_tox[w]))
    return out
if __name__ == "__main__":
    import statistics as st
    print("per-capital net return over run (true vs pool-internal ledger); bands = +-ticks")
    agree = tot = 0; 
    for seed in range(4):
        o = run(seed)
        row = "  ".join(f"w{w}: true {o[w]['true']/o[w]['cap']*1e4:7.2f}bp led {o[w]['led']/o[w]['cap']*1e4:7.2f}bp" for w in WIDTHS)
        rt = sorted(WIDTHS, key=lambda w: -o[w]['true']/o[w]['cap']); rl = sorted(WIDTHS, key=lambda w: -o[w]['led']/o[w]['cap'])
        print(f"seed {seed}: {row}\n         true rank {rt}  ledger rank {rl}  {'SAME' if rt==rl else 'DIFF'}")
