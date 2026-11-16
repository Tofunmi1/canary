import sys, math, statistics as st
from math import sqrt
import replay as R
from replay import Sleeve, run, P, V, D, FEE, CAP, BARS, DAYS
L=120; STEP=10; EPS=1e-5
def static_run(b0,nb,w,tau):
    s=Sleeve('inc',tau=tau); s.open(CAP,P[b0],w); nav=[CAP]; dlt=[s.parts(P[b0])[0]*P[b0]/CAP]
    for i in range(b0+1,b0+nb+1):
        p=P[i]
        if s.sa<=sqrt(p)<=s.sb: s.fees+=s.L*2*sqrt(p)*FEE*tau*V[i]/D
        n=s.nav(p); nav.append(n); dlt.append(s.parts(p)[0]*p/n)
    return nav,dlt
def seg_epochs(nav,dlt,b0,S,days,start_day=0):
    """per-epoch hedged score; hedge reset at the start of each S-bar segment (single delta, endpoint P and NAV)."""
    out=[]
    for k in range(start_day,start_day+days):
        a=(k-start_day)*BARS; tot=0.0
        for j in range(a,a+BARS,S):
            e=min(j+S,a+BARS)
            tot+=(nav[b0*0+e]/nav[j]-1)-dlt[j]*(P[b0+e]/P[b0+j]-1)
        out.append(tot)
    return out
def aimd(e,a=0.01,w0=0.01,wmax=0.2,md=0.5):
    w=w0; ws=[]
    for x in e:
        ws.append(w); w=min(wmax,w+a) if x>EPS else w*md
    return ws
def bet(e,b,lam=0.5,w0=0.01,M=20.0):
    W=1.0; ws=[]
    for x in e:
        ws.append(w0*W); s=max(-1,min(1,x/b)); W=min(M,W*(1+lam*s))
    return ws
def corr(x,y):
    mx,my=st.mean(x),st.mean(y); sx=st.pstdev(x); sy=st.pstdev(y)
    return sum((a-mx)*(b-my) for a,b in zip(x,y))/len(x)/(sx*sy) if sx>0 and sy>0 else float('nan')
tau=float(sys.argv[1])
full={k:run(k,tau) for k in ('twin','inc','adapt')}
rets=[math.log(P[i]/P[i-1]) for i in range(1,len(P))]
SEGS=[1,12,72,288]
data=[]   # per window: dict S -> dict name -> per-epoch hedged list
for s0 in range(0,DAYS-L+1,STEP):
    b0=s0*BARS; nb=L*BARS
    sig=st.pstdev(rets[max(0,b0-BARS):b0])*sqrt(BARS) if b0>BARS else 0.025
    wad=min(0.15,max(0.015,2.5*sig))
    rt=static_run(b0,nb,wad,tau); s3=static_run(b0,nb,0.03,tau)
    d={}
    for S in SEGS:
        h={}
        for nm in ('twin','inc','adapt'):
            nav,dlt,_=full[nm]
            # slice the continuous series to this window (re-index from window start)
            h[nm]=seg_epochs(nav[b0:b0+nb+1],dlt[b0:b0+nb+1],b0,S,L)
        h['rt']=seg_epochs(rt[0],rt[1],b0,S,L); h['s3']=seg_epochs(s3[0],s3[1],b0,S,L)
        d[S]=h
    data.append(d)
def excess(h,cand):
    base=[max(a,b,c) for a,b,c in zip(h['inc'],h['twin'],h['rt'])]
    if cand=='mal':
        x=list(h['adapt']); x[L//4]-=0.25; base=base; return [a-b for a,b in zip(x,base)]
    if cand=='s3':   # static3 is benchmarked against its own twin (itself)
        base=[max(a,b,c) for a,b,c in zip(h['inc'],h['twin'],h['s3'])]
        return [a-b for a,b in zip(h['s3'],base)]
    return [a-b for a,b in zip(h['adapt'],base)]
e1_all=[e for d in data for e in excess(d[1],'adapt')]
b=3*st.pstdev(e1_all)
print(f"##### fee level tau_eff={tau}; baseline = hedge reset every bar (S=1 bar = 5 min); b = {b*100:.3f}%")
print("segment   corr(e_S,e_1)   RMS err / sd(e_1)   sign agreement   | adapt AIMD avg w / BET avg w / AIMD capped | mal AIMD / BET avg w | static3 AIMD / BET avg w")
for S in SEGS:
    cs=[];rm=[];sg=[];res={}
    for cand in ('adapt','mal','s3'):
        A=[];B=[];cap=0;n=0
        for d in data:
            e=excess(d[S],cand); A.append(st.mean(aimd(e))); B.append(st.mean(bet(e,b))); cap+= max(aimd(e))>=0.2-1e-9; n+=1
            if cand=='adapt':
                e1=excess(d[1],'adapt'); cs.append(corr(e,e1)); rm.append(math.sqrt(st.mean([(x-y)**2 for x,y in zip(e,e1)]))/st.pstdev(e1)); sg.append(sum(1 for x,y in zip(e,e1) if (x>0)==(y>0))/len(e))
        res[cand]=(st.mean(A)*100,st.mean(B)*100,cap,n)
    lab={1:'5 min',12:'1 hour',72:'6 hours',288:'24 hours'}[S]
    print(f"{lab:8s}  {st.mean(cs):8.3f}        {st.mean(rm):8.3f}           {st.mean(sg)*100:6.1f}%        | {res['adapt'][0]:5.2f}% / {res['adapt'][1]:5.2f}% / {res['adapt'][2]}/{res['adapt'][3]} | {res['mal'][0]:5.2f}% / {res['mal'][1]:5.2f}% | {res['s3'][0]:5.2f}% / {res['s3'][1]:5.2f}%")
