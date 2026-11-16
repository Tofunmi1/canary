import json, math, random, statistics as st, sys
from math import sqrt
rows=json.load(open('eth5m.json'))
P=[r[1] for r in rows]; V=[r[2] for r in rows]; N=len(P)
BARS=288; DAYS=N//BARS; N=DAYS*BARS; P=P[:N]; V=V[:N]
D=sum(V)/DAYS
FEE=0.0005; SLIP=0.0002; GAS=10.0; CAP=1_000_000.0
def clip(x,a,b): return max(a,min(b,x))
class Sleeve:
    def __init__(s,kind,w=None,tau=0.5,rug_day=None):
        s.kind=kind; s.w=w; s.tau=tau; s.full=(kind=='twin'); s.rug_day=rug_day; s.rugged=False
        s.fees=0.0; s.L=0.0; s.sa=0; s.sb=0; s.last=-10**9; s.rebal=0
    def parts(s,p):
        if s.full: sp=sqrt(p); return s.L/sp, s.L*sp
        sp=clip(sqrt(p),s.sa,s.sb); return s.L*(1/sp-1/s.sb), s.L*(sp-s.sa)
    def val(s,p):
        x,y=s.parts(p); return x*p+y
    def nav(s,p): return s.val(p)+s.fees
    def open(s,W,p,w):
        sp=sqrt(p)
        if s.full: s.L=W/(2*sp); return
        s.sa=sqrt(p/(1+w)); s.sb=sqrt(p*(1+w)); s.L=W/(2*sp-s.sa-p/s.sb)
    def width(s,i,sig):
        k=s.kind
        if k=='inc': return 0.12
        if k=='lazy': return 0.35
        if k=='tight': return 0.0075
        return clip(2.5*sig,0.015,0.15)      # 'adapt' and 'mal'
def run(kind,tau,rug_day=None):
    s=Sleeve(kind,tau=tau,rug_day=rug_day)
    s.open(CAP,P[0],s.width(0,0.025))
    nav=[CAP]; dlt=[ (s.parts(P[0])[0]*P[0])/CAP ]
    rets=[math.log(P[i]/P[i-1]) for i in range(1,N)]
    for i in range(1,N):
        p=P[i]
        # fees accrue to the position held during bar i if it is in range at the close
        if s.full or (s.sa<=sqrt(p)<=s.sb):
            s.fees+= s.L*2*sqrt(p)*FEE*tau*V[i]/D
        if rug_day is not None and not s.rugged and i//BARS>=rug_day:
            s.L*=0.75; s.fees*=0.75; s.rugged=True       # 25% loss event (manipulated mint / drain)
        if not s.full and not (s.sa<=sqrt(p)<=s.sb) and i-s.last>=12:
            sig=st.pstdev(rets[max(0,i-1-BARS):i-1])*sqrt(BARS) if i>BARS else 0.025
            w=s.width(i,sig)
            x_old,_=s.parts(p); W0=s.val(p)+s.fees
            probe=Sleeve(kind); probe.open(W0,p,w); x_new,_=probe.parts(p)
            cost=(FEE+SLIP)*abs(x_old-x_new)*p+GAS
            s.fees=0.0; s.open(W0-cost,p,w); s.last=i; s.rebal+=1
        n=s.nav(p); nav.append(n); dlt.append(s.parts(p)[0]*p/n)
    return nav,dlt,s.rebal
def epochs(nav,dlt,E):
    raw=[];hed=[]
    for k in range(0,DAYS//E):
        a=k*E*BARS; b=min((k+1)*E*BARS,N-1)
        raw.append(nav[b]/nav[a]-1)
        h=0.0
        for i in range(a,b):
            h+=(nav[i+1]/nav[i]-1)-dlt[i]*(P[i+1]/P[i]-1)
        hed.append(h)
    return raw,hed
def controller(cand,inc,twin,E,mode,a=0.01,w0=0.01,wmax=0.20,md=0.5,h=0.0):
    # cand/inc/twin: (raw,hed) epoch lists over a window; returns weights trajectory and win flags
    r,hh=(0,1) if False else (0,1)
    ix=0 if mode=='raw' else 1
    w=w0; ws=[]; wins=0
    for k in range(len(cand[ix])):
        ws.append(w)                       # weight during epoch k
        win = cand[ix][k] - max(inc[ix][k],twin[ix][k]) >= h
        wins+=win
        w = min(wmax,w+a) if win else w*md
        if w<0.0005: w=0.0
    return ws,wins/len(cand[ix])
if __name__=='__main__':
    taus=[float(x) for x in sys.argv[1:]] or [0.5]
    out={}
    for tau in taus:
        res={}
        for kind in ('twin','inc','adapt','tight','lazy'):
            res[kind]=run(kind,tau)
        out[tau]=res
        print(f"\n=== fee level tau_eff={tau} (full-range fee APR {FEE*tau*365*100:.2f}%), {DAYS} days, ETH {P[0]:.0f} -> {P[-1]:.0f}")
        print("strategy  rebalances  total return   hedged alpha/yr")
        for kind,(nav,dlt,rb) in res.items():
            raw,hed=epochs(nav,dlt,1)
            print(f"{kind:8s}  {rb:6d}     {(nav[-1]/CAP-1)*100:8.1f}%     {sum(hed)*365/DAYS*100:8.2f}%")
    json.dump({str(t):{k:(v[0][::288],v[1][::288],v[2]) for k,v in r.items()} for t,r in out.items()},open('series_daily.json','w'))
