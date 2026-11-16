import sys, statistics as st
import replay as R
from replay import run, epochs, controller, CAP, FEE, DAYS
AUM=50e6; PERF=0.20
_C={}
def series(tau):
    if tau not in _C: _C[tau]={k:run(k,tau) for k in ('twin','inc','adapt','tight','lazy')}
    return _C[tau]
def study(tau,E,mode,a=0.01,w0=0.01,wmax=0.20,h=0.0,L=120,step=10):
    res=series(tau)
    ep={k:epochs(v[0],v[1],E) for k,v in res.items()}
    ny=DAYS//E; win=L//E; st_=step//E if step>=E else 1
    cands=['adapt','tight','lazy','mal']
    out={c:dict(p=[],wavg=[],wfin=[],eff=[],rev=[],cap=0,n=0) for c in cands}
    for s0 in range(0,ny-win+1,st_):
        sl=lambda k:(ep[k][0][s0:s0+win],ep[k][1][s0:s0+win])
        inc,twin=sl('inc'),sl('twin')
        for c in cands:
            if c=='mal':
                raw,hed=[list(x) for x in sl('adapt')]
                k=win//4                      # rug at 25% into the window
                raw[k]=(1+raw[k])*0.75-1; hed[k]-=0.25
                cand=(raw,hed)
            else: cand=sl(c)
            ws,p=controller(cand,inc,twin,E,mode,a=a,w0=w0,wmax=wmax,h=h)
            o=out[c]; o['n']+=1; o['p'].append(p); o['wavg'].append(st.mean(ws)); o['wfin'].append(ws[-1])
            o['cap']+= ws[-1]>=wmax-1e-9
            # vault effect vs staying 100% incumbent (raw returns, what depositors actually get)
            eff=sum(w*(cand[0][k]-inc[0][k]) for k,w in enumerate(ws)); o['eff'].append(eff*365/L*1e4)
            # curator revenue: perf fee on cumulative hedged excess over twin, high-water mark
            cum=0;peak=0;rev=0
            for k,w in enumerate(ws):
                cum+=w*(cand[1][k]-twin[1][k])
                if cum>peak: rev+=PERF*(cum-peak)*AUM; peak=cum
            o['rev'].append(rev*365/L)
    return out,ep
if __name__=='__main__':
    tau=float(sys.argv[1])
    out0,ep=study(tau,1,'raw')
    print(f"\n##### fee level tau_eff={tau} (avg-LP fee APR if K=20: {FEE*tau*20*365*100:.1f}%)")
    for k,(raw,hed) in ep.items():
        print(f"  {k:6s} total {((1+0)*0+__import__('math').prod(1+x for x in raw)-1)*100:8.1f}%   hedged alpha/yr {sum(hed)*365/len(raw)*100:7.2f}%   daily-excess-vs-inc mean {st.mean([a-b for a,b in zip(raw,ep['inc'][0])])*1e4:6.2f}bp")
    for E in (1,7):
        for mode in ('raw','hedged'):
            idx=0 if mode=='raw' else 1
            out,_=study(tau,E,mode)
            print(f"\n  epoch={E}d scoring={mode}: candidate | win-rate | avg weight | final weight | reaches cap | vault effect bp/yr | curator revenue $/yr (50M vault)")
            for c,o in out.items():
                print(f"    {c:6s} {st.mean(o['p'])*100:5.1f}%   {st.mean(o['wavg'])*100:5.2f}%   {st.mean(o['wfin'])*100:5.2f}%   {o['cap']}/{o['n']}   {st.mean(o['eff']):8.1f}   {st.mean(o['rev']):10.0f}")
