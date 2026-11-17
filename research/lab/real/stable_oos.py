import sys, numpy as np
import stable_replay as SR
from stable_replay import run, DAYS, BARS_DAY
half=DAYS//2
def apr(nav,days): return ((nav[-1]/nav[0])**(365/days)-1)*100
def seg(kind,b0,nb,**kw):
    r=run(kind,b0,nb,**kw); return apr(r[0],nb/BARS_DAY), r[2]
print(f"{'strategy':22s} {'1st half APR':>13s} {'2nd half APR':>13s} | twin 1st/2nd")
tw=[apr(run('twin',0,half*BARS_DAY)[0],half), apr(run('twin',half*BARS_DAY,half*BARS_DAY)[0],half)]
for w in (0.0001,0.0002,0.0005,0.001,0.002,0.005):
    a=seg('static',0,half*BARS_DAY,width=w)[0]; b=seg('static',half*BARS_DAY,half*BARS_DAY,width=w)[0]
    print(f"static +-{w*100:.3f}%        {a:13.2f} {b:13.2f} | {tw[0]:.2f}/{tw[1]:.2f}")
for w in (0.0002,0.0005,0.001,0.005):
    a=seg('rec',0,half*BARS_DAY,width=w); b=seg('rec',half*BARS_DAY,half*BARS_DAY,width=w)
    print(f"recentre +-{w*100:.3f}%      {a[0]:13.2f} {b[0]:13.2f} | rebalances {a[1]}/{b[1]}")
