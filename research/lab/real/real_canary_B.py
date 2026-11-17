import sys, math, statistics as st, numpy as np
import real_replay as RR
from real_replay import run, close, NBU, BARS_DAY, DAYS
EPS=1e-5; LD=60; STEP=10
price=close[:NBU]**2
def epochs(nav,dl,pr0):
    # scoring rule B: one hedge per day, delta fixed at the start of the day (what the hook's checkpoints do)
    n=len(nav)//BARS_DAY; raw=[];hed=[]
    for k in range(n):
        j0=k*BARS_DAY; j1=min((k+1)*BARS_DAY,len(nav)-1)
        rc=nav[j1]/nav[j0]-1; rp=pr0[min(j1,len(pr0)-1)]/pr0[j0]-1
        raw.append(rc); hed.append(rc-dl[j0]*rp)
    return raw,hed
full={k:run(k) for k in ('twin','inc','adapt')}
ep={k:epochs(v[0],v[1],price) for k,v in full.items()}
yrs=DAYS/365
def aimd(e,a=0.01,w0=0.01,wmax=0.2,md=0.5):
    w=w0; ws=[]
    for x in e: ws.append(w); w=min(wmax,w+a) if x>EPS else w*md
    return ws
def bet(e,b,lam=0.5,w0=0.01,M=20.0):
    W=1.0; ws=[]
    for x in e: ws.append(w0*W); s=max(-1,min(1,x/b)); W=min(M,W*(1+lam*s))
    return ws
W=[]; es=[]
for s0 in range(0,DAYS-LD+1,STEP):
    b0=s0*BARS_DAY; nb=LD*BARS_DAY; pw=close[b0:b0+nb]**2
    sl=lambda k:(ep[k][0][s0:s0+LD],ep[k][1][s0:s0+LD])
    s3=run('static',b0,nb,0.03); s3e=epochs(s3[0],s3[1],pw)
    wad=min(0.15,max(0.015,RR.KADAPT*RR.sigday(b0)))
    rt=run('static',b0,nb,wad); rte=epochs(rt[0],rt[1],pw)
    inc,tw,ad=sl('inc'),sl('twin'),sl('adapt')
    base=[max(a,b,c) for a,b,c in zip(inc[1],tw[1],rte[1])]
    mal_h=list(ad[1]); mal_h[LD//4]-=0.25; mal_r=list(ad[0]); mal_r[LD//4]=(1+mal_r[LD//4])*0.75-1
    base3=[max(a,b,c) for a,b,c in zip(inc[1],tw[1],s3e[1])]
    W.append(dict(inc=inc,tw=tw,ad=ad,rt=rte,s3=s3e,
        e_adapt=[a-b for a,b in zip(ad[1],base)], e_mal=[a-b for a,b in zip(mal_h,base)], e_s3=[a-b for a,b in zip(s3e[1],base3)],
        skill=sum(a-b for a,b in zip(ad[1],rte[1]))/LD*365))
b=3*st.pstdev([x for w in W for x in w['e_adapt']])
print(f"real pool lpFee {RR.LPFEE}: {DAYS} days, {len(W)} windows of {LD} days; bet scale b={b*100:.3f}%")
print(f"active re-ranging (adapt minus its own static start range) mean {st.mean(w['skill'] for w in W)*100:.2f}%/yr, sd across windows {st.pstdev([w['skill'] for w in W])*100:.1f}")
print(f"windows where adapt beats max(incumbent, twin, range twin) on more than half the days: {sum(1 for w in W if sum(1 for x in w['e_adapt'] if x>0)>LD/2)}/{len(W)}")
print("candidate  rule  avg weight  reached cap   vault effect bp/yr (vs 100% incumbent)")
for name,key,cr in (('adapt','e_adapt','ad'),('mal','e_mal','ad'),('static3','e_s3','s3')):
    for rule in ('AIMD','BET'):
        wts=[];cap=0;eff=[]
        for w in W:
            e=w[key]; ws=aimd(e) if rule=='AIMD' else bet(e,b)
            wts.append(st.mean(ws)); cap+= max(ws)>=0.2-1e-9 if rule=='AIMD' else max(ws)>=0.2-1e-9
            raw=w[cr][0]
            if name=='mal':
                raw=list(w['ad'][0]); raw[LD//4]=(1+raw[LD//4])*0.75-1
            eff.append(sum(wt*(r-i) for wt,r,i in zip(ws,raw,w['inc'][0]))*365/LD*1e4)
        print(f"{name:9s}  {rule:4s}  {st.mean(wts)*100:6.2f}%     {cap}/{len(W)}        {st.mean(eff):8.1f}")
