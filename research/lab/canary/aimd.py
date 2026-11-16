import random, statistics as st
def run(p, q, a, w0, wmax, md, epochs, rng):
    # win prob p marginal; persistence: P(win|prev win)=q, P(win|prev loss)=r so that stationary = p
    r = max(0.0, min(1.0, (p - p*q)/(1-p))) if p<1 else 1.0
    w=w0; prev = rng.random()<p; ws=[]; reached=None
    for t in range(epochs):
        win = rng.random() < (q if prev else r)
        prev = win
        w = min(wmax, w+a) if win else w*md
        if reached is None and w>=wmax-1e-12: reached=t+1
        ws.append(w)
    return ws, reached
def study(p,q,a=0.01,w0=0.01,wmax=0.20,md=0.5,epochs=180,N=4000,seed=1):
    rng=random.Random(seed); means=[]; reach=0; times=[]
    for _ in range(N):
        ws,rc=run(p,q,a,w0,wmax,md,epochs,rng); means.append(st.mean(ws[epochs//2:]))
        if rc: reach+=1; times.append(rc)
    return st.mean(means), reach/N, (st.median(times) if times else None)
print("a=1%, w0=1%, wmax=20%, halve on loss, 180 epochs")
print("p    persistence q   mean w (2nd half)   theory 2ap/(1-p)   P(reach wmax)   median epochs")
for p in (0.3,0.4,0.5,0.6,0.7,0.8):
    for q in (None,0.7):
        qq = p if q is None else max(q,p)
        m,pr,mt=study(p,qq)
        th=2*0.01*p/(1-p)
        print(f"{p:.1f}  {'iid' if q is None else 'q=%.1f'%qq:>8}        {m*100:6.2f}%            {min(th,0.2)*100:6.2f}%          {pr*100:6.2f}%        {mt}")
