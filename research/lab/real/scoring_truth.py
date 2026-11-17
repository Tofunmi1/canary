import sys, numpy as np
import real_replay as RR
from real_replay import run, close, NBU, BARS_DAY, DAYS
price=close[:NBU]**2; yrs=DAYS/365; ND=DAYS
def per_epoch(nav,dl,tw_nav,tw_dl):
    """four scores per day: A per-bar hedged, B endpoint hedged (1 hedge/day), C delta-matched twin+HODL benchmark, D raw excess over twin"""
    A=[];B=[];C=[];D=[]
    hb=(nav[1:]/nav[:-1]-1)-dl[:-1]*(price[1:]/price[:-1]-1)
    for k in range(ND):
        j0=k*BARS_DAY; j1=min((k+1)*BARS_DAY,len(nav)-1)
        A.append(float(hb[j0:j1].sum()))
        rc=nav[j1]/nav[j0]-1; rp=price[j1]/price[j0]-1; d0=dl[j0]
        B.append(rc-d0*rp)
        rt=tw_nav[j1]/tw_nav[j0]; dT=tw_dl[j0]
        # weights a (twin), b (ETH), c (cash) with a+b+c=1, a*dT+b=d0, all >=0, twin weight as large as possible
        if d0>=dT: a=min(1.0,(1-d0)/(1-dT),d0/dT)
        else: a=min(1.0,d0/dT)
        b=d0-a*dT; c=1-a-b
        bench=a*rt+b*(price[j1]/price[j0])+c
        C.append(nav[j1]/nav[j0]-bench)
        D.append(nav[j1]/nav[j0]-rt)
    return np.array(A),np.array(B),np.array(C),np.array(D)
tw=run('twin')
print(f"pool lpFee {RR.LPFEE}  ({DAYS} days, ETH {price[0]**0.5*1e6*0+ (close[0]**2*1e12):.0f}->{close[NBU-1]**2*1e12:.0f})  twin total {(tw[0][-1]/tw[0][0]-1)*100:.1f}%")
print("annualised mean daily excess over the twin, by scoring rule, and what depositors actually got (total return minus twin total return):")
print("strategy              A per-bar hedged   B 1 hedge/day   C delta-matched bench   D raw vs twin  |  actual total ret   minus twin")
rows=[]
for name,kind,w in (("recentre +-2%","inc",0.02),("recentre +-5%","inc",0.05),("recentre +-12%","inc",0.12),("vol-adaptive k=2.5","adapt",None),("static +-5%","static",0.05),("static +-25%","static",0.25)):
    RR.KADAPT=2.5
    nav,dl,rb=run(kind,width=w)
    A,B,C,D=per_epoch(nav,dl,tw[0],tw[1])
    tot=nav[-1]/nav[0]-1; ttot=tw[0][-1]/tw[0][0]-1
    print(f"{name:20s} {A.sum()/yrs*100:12.1f}%   {B.sum()/yrs*100:12.1f}%   {C.sum()/yrs*100:14.1f}%   {D.sum()/yrs*100:12.1f}%   |  {tot*100:10.1f}%   {(tot-ttot)*100:10.1f}%")
