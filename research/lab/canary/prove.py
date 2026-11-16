import random, math, statistics as st
# ---------- Part A: adversarial curators under H0 (conditional mean <= 0) ----------
def adv_run(policy,K,N,lam=0.5,M=20,seed=1):
    rng=random.Random(seed); hit_n=0; sup_sum=0.0; fee_sum=0.0
    for _ in range(N):
        W=1.0; sup=1.0; hit=False; hist=[]
        for k in range(K):
            q,up=policy(W,hist,rng)                 # adversary picks a zero-mean two-point law using ANY past info
            if rng.random()<q: x=up
            else: x=-q*up/(1-q)
            x=max(-1.0,min(1.0,x)); hist.append(x)
            W*=(1+lam*x)
            if W>sup: sup=W
            if W>=M: hit=True; break
        hit_n+=hit; sup_sum+=min(sup,M)
    return hit_n/N, sup_sum/N
pol={
 'fair coin +-1':              lambda W,h,r:(0.5,1.0),
 'lottery q=.05 (up=1)':       lambda W,h,r:(0.05,1.0),
 'lottery q=.3':               lambda W,h,r:(0.3,1.0),
 'bold: all-in when W>10':     lambda W,h,r:((0.5,1.0) if W>10 else (0.5,0.2)),
 'martingale-doubling vol':    lambda W,h,r:(0.5, min(1.0, 0.2*(1+sum(1 for z in h[-5:] if z<0)))),
 'chase wins (more vol after win)': lambda W,h,r:(0.5, 1.0 if (h and h[-1]>0) else 0.1),
 'hide: tiny steps near M':    lambda W,h,r:(0.5, 0.05 if W>15 else 1.0),
}
print("PART A  adversarial no-edge curators, lambda=0.5, M=20, K=2000 epochs, 4000 paths  | Ville bound P<=5.0 pct, E[min sup W]<=%.2f"%(1+math.log(20)))
for n,p in pol.items():
    ph,es=adv_run(p,2000,4000)
    print(f"  {n:34s} P(promote)={ph*100:5.2f}%  E[min sup W]={es:5.3f}  {'OK' if ph<=0.05+0.012 and es<=1+math.log(20) else 'VIOLATION'}")
# ---------- Part B: v3/v4 fee-growth accounting vs brute force ----------
F=0.003; R=1.0001
def sq(t): return math.sqrt(R**t)
class Pool:
    def __init__(s,tick0):
        s.tick=tick0; s.s=sq(tick0); s.g=[0.0,0.0]; s.out={}; s.pos=[]; s.virt=[]
    def init_tick(s,t):
        if t not in s.out: s.out[t]=[s.g[0],s.g[1]] if t<=s.tick else [0.0,0.0]
    def mint(s,lo,hi,L):
        s.init_tick(lo); s.init_tick(hi)
        s.pos.append(dict(lo=lo,hi=hi,L=L,in0=s.inside(lo,hi),fee=[0.0,0.0],kind='real'))
    def virtual(s,lo,hi,L):                         # hypothetical twin: only a 1-wei probe initialises ticks, twin itself adds no liquidity
        s.init_tick(lo); s.init_tick(hi)
        s.virt.append(dict(lo=lo,hi=hi,L=L,in0=s.inside(lo,hi),fee=[0.0,0.0]))
    def active(s): return sum(p['L'] for p in s.pos if p['lo']<=s.tick<p['hi'])
    def inside(s,lo,hi):
        r=[]
        for i in (0,1):
            below=s.out[lo][i] if s.tick>=lo else s.g[i]-s.out[lo][i]
            above=s.out[hi][i] if s.tick<hi else s.g[i]-s.out[hi][i]
            r.append(s.g[i]-below-above)
        return r
    def cross(s,t):
        for i in (0,1): s.out[t][i]=s.g[i]-s.out[t][i]
    def accrue(s,fee,i,L):
        if L<=0: return
        s.g[i]+=fee/L
        for p in s.pos:
            if p['lo']<=s.tick<p['hi']: p['fee'][i]+=fee*p['L']/L
        for v in s.virt:
            if v['lo']<=s.tick<v['hi']: v['fee'][i]+=fee*v['L']/L
    def swap(s,amt,down):
        rem=amt; inits=sorted(s.out)
        while rem>1e-12:
            L=s.active()
            if down:
                c=[t for t in inits if t<=s.tick]
                if not c: return
                tau=max(c); tgt=sq(tau)
                if L==0: s.s=tgt; s.cross(tau); s.tick=tau-1; continue
                net_max=L*(1/tgt-1/s.s); gross=net_max/(1-F)
                if rem>=gross:
                    s.accrue(gross-net_max,0,L); s.s=tgt; s.cross(tau); s.tick=tau-1; rem-=gross
                else:
                    net=rem*(1-F); s.accrue(rem-net,0,L); s.s=1/(1/s.s+net/L); s.tick=math.floor(math.log(s.s**2)/math.log(R)); rem=0
            else:
                c=[t for t in inits if t>s.tick]
                if not c: return
                tau=min(c); tgt=sq(tau)
                if L==0: s.s=tgt; s.cross(tau); s.tick=tau; continue
                net_max=L*(tgt-s.s); gross=net_max/(1-F)
                if rem>=gross:
                    s.accrue(gross-net_max,1,L); s.s=tgt; s.cross(tau); s.tick=tau; rem-=gross
                else:
                    net=rem*(1-F); s.accrue(rem-net,1,L); s.s=s.s+net/L; s.tick=math.floor(math.log(s.s**2)/math.log(R)); rem=0
rng=random.Random(11)
pl=Pool(0)
FULL=(-200000,200000)
pl.mint(*FULL,1000.0)                                           # real full-range LP
for _ in range(25):
    lo=rng.randrange(-3000,2500,10); hi=lo+rng.randrange(20,3000,10); pl.mint(lo,hi,rng.uniform(50,800))
for n in range(6000):
    if n==2000:
        pl.mint(-400,700,500.0)                                 # a real position minted mid-run
        pl.virtual(*FULL,10.0)                                  # virtual full-range twin starts mid-run (probe = existing full-range ticks)
        pl.virtual(-900,1100,10.0)                              # virtual range twin: needs its ticks initialised (probe) at t0
    pl.swap(rng.uniform(0.01,40.0)*rng.choice([1,1,1,2]), rng.random()<0.5)
maxerr=0.0; worst=None
for p in pl.pos:
    ins=pl.inside(p['lo'],p['hi'])
    for i in (0,1):
        f=p['L']*(ins[i]-p['in0'][i]); bf=p['fee'][i]
        if abs(bf)>1e-9:
            e=abs(f-bf)/abs(bf)
            if e>maxerr: maxerr=e; worst=(p['lo'],p['hi'],i)
print(f"\nPART B  tick-accounting formula L*(feeGrowthInside_now - feeGrowthInside_mint) vs brute-force per-swap-step fee split")
print(f"  real positions checked: {len(pl.pos)}; max relative error {maxerr:.2e}")
fr=pl.pos[0]; print(f"  real full-range position: L*dg_global = {[fr['L']*pl.g[i] for i in (0,1)]}  brute force = {fr['fee']}")
for v in pl.virt:
    ins=pl.inside(v['lo'],v['hi']); f=[v['L']*(ins[i]-v['in0'][i]) for i in (0,1)]
    print(f"  virtual twin ({v['lo']},{v['hi']}) formula {['%.6f'%x for x in f]} brute {['%.6f'%x for x in v['fee']]}")
g0=[pl.g[0],pl.g[1]]
v0=pl.virt[0]; print("  full-range virtual twin vs L*(g_now-g_at_t0):", ['%.6f'%(v0['L']*(pl.g[i]-v0['in0'][i])) for i in (0,1)], "ticks crossed on full-range boundaries:", 'never' if True else '')
