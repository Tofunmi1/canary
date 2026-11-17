import sys, numpy as np
import real_replay as RR
price=RR.close[:RR.NBU]**2; yrs=RR.DAYS/365
tw=RR.run('twin'); rtw,htw=RR.epochs(tw[0],tw[1],price)
print(f"pool lpFee {RR.LPFEE}: twin total {(tw[0][-1]/tw[0][0]-1)*100:.1f}%  hedged alpha/yr {sum(htw)/yrs*100:.2f}%")
print("strategy                 rebal  total ret  hedged alpha/yr  vs twin (alpha diff/yr)  days beating twin")
rows=[]
for w in (0.02,0.05,0.12,0.25,0.5):
    nav,dl,rb=RR.run('inc',width=w); r,h=RR.epochs(nav,dl,price); rows.append((f"recentre +-{int(w*100)}%",rb,nav,h))
for k in (1.5,2.5,4.0,6.0):
    RR.KADAPT=k; nav,dl,rb=RR.run('adapt'); r,h=RR.epochs(nav,dl,price); rows.append((f"vol-adaptive k={k}",rb,nav,h))
for w in (0.05,0.25,0.5):
    nav,dl,rb=RR.run('static',width=w); r,h=RR.epochs(nav,dl,price); rows.append((f"static +-{int(w*100)}%",rb,nav,h))
for name,rb,nav,h in rows:
    beat=sum(1 for a,b in zip(h,htw) if a>b)/len(h)
    print(f"{name:22s} {rb:6d}  {(nav[-1]/nav[0]-1)*100:8.1f}%  {sum(h)/yrs*100:12.2f}%  {(sum(h)-sum(htw))/yrs*100:16.2f}%  {beat*100:12.1f}%")
