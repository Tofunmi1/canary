import sys, math, statistics as st
from math import sqrt
import replay as R
from replay import Sleeve, run, epochs, controller, P, V, D, FEE, CAP, BARS, DAYS
AUM=50e6; PERF=0.20; L=120; STEP=10; EPS=1e-5
def static_run(b0,nb,w,tau):
    s=Sleeve('inc',tau=tau); s.open(CAP,P[b0],w)
    nav=[CAP]; dlt=[s.parts(P[b0])[0]*P[b0]/CAP]
    for i in range(b0+1,b0+nb+1):
        p=P[i]
        if s.sa<=sqrt(p)<=s.sb: s.fees+= s.L*2*sqrt(p)*FEE*tau*V[i]/D
        n=s.nav(p); nav.append(n); dlt.append(s.parts(p)[0]*p/n)
    return nav,dlt
def ep_local(b0,nav,dlt,days):
    raw=[];hed=[]
    for k in range(days):
        a=k*BARS;b=(k+1)*BARS
        raw.append(nav[b]/nav[a]-1)
        hed.append(sum((nav[i+1]/nav[i]-1)-dlt[i]*(P[b0+i+1]/P[b0+i]-1) for i in range(a,b)))
    return raw,hed
def mx(a,b): return ([max(x,y) for x,y in zip(a[0],b[0])],[max(x,y) for x,y in zip(a[1],b[1])])
def fee_rev(ws,cand,base):
    cum=0;peak=0;rev=0
    for k,w in enumerate(ws):
        cum+=w*(cand[1][k]-base[1][k])
        if cum>peak: rev+=PERF*(cum-peak)*AUM; peak=cum
    return rev*365/L

def clip(x,a,b): return max(a,min(b,x))
def ctrl_bet(cand,base,b,lam=0.5,w0=0.01,M=20.0):
    W=1.0; ws=[]; hit=False
    for k in range(len(cand[1])):
        ws.append(w0*W)
        s=clip((cand[1][k]-base[1][k])/b,-1,1)
        W=min(M,W*(1+lam*s))
        if W>=M: hit=True
    return ws,hit
tau=float(sys.argv[1])
full={k:run(k,tau) for k in ('twin','inc','adapt')}
ep={k:epochs(v[0],v[1],1) for k,v in full.items()}
rets=[math.log(P[i]/P[i-1]) for i in range(1,len(P))]
W_=[]; es=[]
for s0 in range(0,DAYS-L+1,STEP):
    b0=s0*BARS; nb=L*BARS
    sl=lambda k:(ep[k][0][s0:s0+L],ep[k][1][s0:s0+L])
    inc,twin=sl('inc'),sl('twin')
    sig=st.pstdev(rets[max(0,b0-BARS):b0])*sqrt(BARS) if b0>BARS else 0.025
    wad=min(0.15,max(0.015,2.5*sig))
    rt=ep_local(b0,*static_run(b0,nb,wad,tau),L); st3=ep_local(b0,*static_run(b0,nb,0.03,tau),L)
    adapt=sl('adapt'); W_.append((inc,twin,rt,st3,adapt))
    base=mx(mx(twin,rt),inc); es+= [adapt[1][k]-base[1][k] for k in range(L)]
b=3*st.pstdev(es)
print(f"##### fee level tau_eff={tau}: bet scale b = 3 sd(daily hedged excess) = {b*100:.3f}%, lambda=0.5, M=20")
res={}
for (inc,twin,rt,st3,adapt) in W_:
    mal=[list(x) for x in adapt]; k=L//4; mal[0][k]=(1+mal[0][k])*0.75-1; mal[1][k]-=0.25; mal=tuple(mal)
    cands={'adapt':(adapt,rt),'mal':(mal,rt),'static3':(st3,st3)}
    for c,(cd,rtc) in cands.items():
        for bench,base2 in (('full+range+inc',mx(mx(twin,rtc),inc)),):
            ws,p=controller(cd,inc,mx(twin,rtc),1,'hedged',h=EPS); hit=max(ws)>=0.2-1e-9
            for rule,(w_,h_) in (('AIMD',(ws,hit)),('BET',ctrl_bet(cd,base2,b))):
                o=res.setdefault((c,rule),dict(w=[],hit=[],eff=[],rev=[],loss=[]))
                o['w'].append(st.mean(w_));o['hit'].append(h_)
                o['eff'].append(sum(w*(cd[0][k]-inc[0][k]) for k,w in enumerate(w_))*365/L*1e4)
                o['rev'].append(fee_rev(w_,cd,mx(twin,rtc)))
                o['loss'].append(min(0,sum(w*(cd[1][k]-mx(twin,rtc)[1][k]) for k,w in enumerate(w_)))*1e4)
print("candidate rule  avg weight  reached cap  vault effect bp/yr  curator revenue $/yr  worst-case scored loss (bp of NAV) mean")
for (c,r),o in res.items():
    print(f"{c:8s} {r:5s}  {st.mean(o['w'])*100:6.2f}%    {sum(o['hit'])}/{len(o['hit'])}        {st.mean(o['eff']):8.1f}           {st.mean(o['rev']):10.0f}          {st.mean(o['loss']):8.2f}")
