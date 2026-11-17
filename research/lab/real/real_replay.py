import json, math, sys, statistics as st
import numpy as np
d=json.load(open(sys.argv[1])); R=d['rows']
LPFEE=int(sys.argv[2]) if len(sys.argv)>2 else 500; BARBLK=25; BARS_DAY=288
COST=0.000725; GAS=5.0; CAPUSD=1e5; KADAPT=2.5
def sgn(v):
    v&=(1<<128)-1
    return v-(1<<128) if v>=(1<<127) else v
blk=np.array([r[0] for r in R],dtype=np.int64)
a0=np.array([float(sgn(r[2])) for r in R]); a1=np.array([float(sgn(r[3])) for r in R])
sp=np.array([float(r[4]) for r in R])/2.0**96
Lact=np.array([float(r[5]) for r in R])
pre=np.concatenate([[sp[0]],sp[:-1]])
down=sp<pre
inp=np.where(down,np.abs(a0),np.abs(a1))
feeval=np.where(down,inp*LPFEE/1e6*sp**2,inp*LPFEE/1e6)     # LP fee of the swap, in token1 raw units
bar=(blk-blk[0])//BARBLK; NB=int(bar[-1])+1
starts=np.searchsorted(bar,np.arange(NB+1))
close=np.empty(NB); last=pre[0]
for b in range(NB):
    i0,i1=starts[b],starts[b+1]
    if i1>i0: last=sp[i1-1]
    close[b]=last
DAYS=NB//BARS_DAY; NBU=DAYS*BARS_DAY
lr=np.diff(np.log(close**2)); lr=np.concatenate([[0.0],lr])
c1=np.cumsum(lr); c2=np.cumsum(lr**2)
def sigday(b):
    if b<BARS_DAY+1: return 0.025
    n=BARS_DAY; s1=c1[b]-c1[b-n]; s2=c2[b]-c2[b-n]
    return math.sqrt(max(s2/n-(s1/n)**2,0))*math.sqrt(BARS_DAY)
def fees_range(i0,i1,L,sa,sb):
    if i1<=i0: return 0.0
    p0=pre[i0:i1]; p1=sp[i0:i1]; fv=feeval[i0:i1]; Lp=Lact[i0:i1]
    lo=np.maximum(np.minimum(p0,p1),sa); hi=np.minimum(np.maximum(p0,p1),sb)
    ov=hi>lo
    if not ov.any(): return 0.0
    dn=p1<p0
    tot=np.where(dn,1/p1-1/p0,p1-p0); piece=np.where(dn,1/np.maximum(lo,1e-30)-1/np.maximum(hi,1e-30),hi-lo)
    frac=np.where(ov&(tot>0),piece/np.where(tot>0,tot,1),0.0)
    return float((fv*frac*(L/(Lp+L))).sum())
def fees_full(i0,i1,L):
    if i1<=i0: return 0.0
    return float((feeval[i0:i1]*(L/(Lact[i0:i1]+L))).sum())
def val(L,sa,sb,s):
    sc=min(max(s,sa),sb); x=L*(1/sc-1/sb); y=L*(sc-sa); return x*s*s+y, x*s*s
def openpos(W,s,w):
    sa=math.sqrt(s*s/(1+w)); sb=math.sqrt(s*s*(1+w)); L=W/(2*s-sa-s*s/sb); return L,sa,sb
CAP=CAPUSD*1e6      # raw USDC units
def run(kind,b0=0,nb=None,width=None):
    nb=(NBU-b0) if nb is None else nb
    s0=close[b0]
    if kind=='twin':
        L=CAP/(2*s0); nav=[];dl=[];fees=0.0
        for k in range(nb):
            b=b0+k; fees+=fees_full(starts[b],starts[b+1],L); v=2*L*close[b]
            nav.append(v+fees); dl.append(0.5*v/(v+fees))
        return np.array(nav),np.array(dl),0
    static=kind in('static',)
    w=width if width is not None else {'inc':0.12,'lazy':0.35,'tight':0.0075,'adapt':min(0.15,max(0.015,KADAPT*sigday(b0))),'static':0.03}[kind]
    L,sa,sb=openpos(CAP,s0,w); fees=0.0; last=-10**9; rebal=0; nav=[];dl=[]
    for k in range(nb):
        b=b0+k; fees+=fees_range(starts[b],starts[b+1],L,sa,sb); s=close[b]
        if not static and not (sa<=s<=sb) and k-last>=12:
            v,ev=val(L,sa,sb,s); W0=v+fees
            if kind=='adapt': w=min(0.15,max(0.015,KADAPT*sigday(b)))
            Ln,san,sbn=openpos(W0,s,w); x_old=ev/(s*s); x_new=Ln*(1/s-1/sbn)
            cost=COST*abs(x_old-x_new)*s*s+GAS*1e6
            L,sa,sb=openpos(max(W0-cost,1.0),s,w); fees=0.0; last=k; rebal+=1
        v,ev=val(L,sa,sb,s); nav.append(v+fees); dl.append(ev/(v+fees))
    return np.array(nav),np.array(dl),rebal
def hedged_bars(nav,dl,price):      # per-bar hedged return, hedge reset every bar
    r=nav[1:]/nav[:-1]-1; pr=price[1:]/price[:-1]-1
    return dl[:-1]*0+ (r-dl[:-1]*pr)
def epochs(nav,dl,price0):
    """per-day raw and hedged returns from bar series; price0 = close^2 aligned with the series"""
    hb=hedged_bars(nav,dl,price0); n=len(nav)//BARS_DAY
    raw=[nav[min((k+1)*BARS_DAY,len(nav)-1)]/nav[k*BARS_DAY]-1 for k in range(n)]
    hed=[float(hb[k*BARS_DAY:(k+1)*BARS_DAY-1].sum()) for k in range(n)]
    return raw,hed
if __name__=='__main__':
    print(f"swaps {len(R)}, bars {NB}, days {DAYS}, ETH {1e12/ (close[0]**2*1e18/1e6)*1e0:.0f}? (price check below)")
    pr=lambda s: (s*s)*1e12            # USDC per ETH = raw price * 1e12
    print(f"ETH/USDC from pool: start {pr(close[0]):.0f}  end {pr(close[NBU-1]):.0f}  min {pr(close.min()):.0f} max {pr(close.max()):.0f}")
    print(f"mean active liquidity {Lact.mean():.3e}; swaps/day {len(R)/DAYS:.0f}; LP fee income / day on pool (USDC) {feeval.sum()/DAYS/1e6:.0f}")
    price=close[:NBU]**2
    res={}
    for k in ('twin','inc','adapt','lazy','tight'):
        nav,dl,rb=run(k); raw,hed=epochs(nav,dl,price); res[k]=(nav,dl,rb,raw,hed)
        yrs=DAYS/365
        print(f"{k:6s} rebal {rb:5d}  total {(nav[-1]/nav[0]-1)*100:8.1f}%   hedged alpha/yr {sum(hed)/yrs*100:8.2f}%   daily hedged sd {np.std(hed)*100:.3f}%")
    json.dump({k:[v[3],v[4]] for k,v in res.items()},open('real_epochs.json','w'))
