"""Reference-marked hedged P&L, tick-time vs clock scoring, universal-LP mixture, reversal ratio.
usage: python3 -I ticktime2.py swaps_exact.json REF HBP widths [binance5m.json]
REF: one (stables, fair price 1) | bin (Binance 5m close, interpolated)
widths: comma list; prefix s for static (s0.001), r for re-centre when out of range (r0.05); full range twin is always expert 0.
Hedged P&L per segment at reference price q: (x1-x0)*q + (y1-y0) + fees*... (all token1 raw), i.e. value change minus delta*dq."""
import sys, json, math
import numpy as np
d = json.load(open(sys.argv[1])); R = d['rows']; REF = sys.argv[2]; HB = float(sys.argv[3]) * 1e-4
specs = sys.argv[4].split(',')
t0, t1, b0, b1 = d['t0'], d['t1'], d['b0'], d['b1']; bt = (t1 - t0) / (b1 - b0)
T = t0 + (np.array([r[0] for r in R], float) - b0) * bt
import os
if os.environ.get('BLOCKTS'):
    _bt = np.array(json.load(open(os.environ['BLOCKTS'])), float); T = np.interp(np.array([r[0] for r in R], float), _bt[:, 0], _bt[:, 1])
TMIN = float(os.environ.get('TMIN', 0)); TMAX = float(os.environ.get('TMAX', 1e12)); BSHIFT = float(os.environ.get('BSHIFT', 300))
keep = np.where((T >= TMIN) & (T <= TMAX))[0]; R = [R[i] for i in keep]; T = T[keep]
s = np.array([r[4] for r in R], float) / 2.0**96
a0 = np.array([r[2] for r in R], float); a1 = np.array([r[3] for r in R], float)
Lseg = np.array([r[5] for r in R], float); fee = np.array([r[7] for r in R], float) / 1e6
sp = np.concatenate([[s[0]], s[:-1]]); N = len(R)
KEY = [(r[0], r[1]) for r in R]; BLK = [r[0] for r in R]
SEND = np.array([i == N - 1 or KEY[i] != KEY[i + 1] for i in range(N)])     # last segment of a swap
BEND = np.array([i == N - 1 or BLK[i] != BLK[i + 1] for i in range(N)])     # last segment of a block
if REF == 'one':
    q = np.ones(N)
elif REF == 'pool':
    q = s * s
else:
    bn = json.load(open(sys.argv[5])); bt_ = np.array([x[0] / (1000 if x[0] > 1e11 else 1) + BSHIFT for x in bn]); bc = np.array([x[1] for x in bn])
    q = np.interp(T, bt_, bc) / (s[0] ** 2 * 1e12) * s[0] ** 2      # USD/ETH -> raw token1 per raw token0 (6 vs 18 decimals)
    q = np.interp(T, bt_, bc) * 1e-12
    if os.environ.get('BASIS', '1') == '1':
        g = np.log(s * s / q); hb_ = ((T - T[0]) // 3600).astype(int)
        med = np.array([np.median(g[hb_ == h]) if (hb_ == h).any() else np.nan for h in range(hb_.max() + 1)])
        ok = ~np.isnan(med); hc = np.arange(len(med))[ok] * 3600 + 1800 + T[0]
        q = q * np.exp(np.interp(T, hc, med[ok]))
        print(f"basis removed: mean {g.mean()*1e4:+.2f}bp, hourly-median sd {np.nanstd(med)*1e4:.2f}bp")
feev = np.where(a0 > 0, a0 * q, a1) * fee                       # fee paid by the segment, valued at reference
V = 1e12; DAY = 86400; days = ((T - T[0]) // DAY).astype(int); ND = days.max() + 1
lp = 2 * np.log(s)
def passages(h):
    idx = []; dirs = []; ref = lp[0]
    for i, x in enumerate(lp):
        if not BEND[i]: continue
        if abs(x - ref) >= h:
            n = int(abs(x - ref) // h); sg = 1 if x > ref else -1; ref += sg * n * h; idx.extend([i] * n); dirs.extend([sg] * n)
    return np.array(idx), np.array(dirs)
def xy(L, x, sa, sb):
    c = min(max(x, sa), sb); return L * (1 / c - 1 / sb), L * (c - sa)
def stream(spec):
    kind = spec[0] if spec[0] in 'sr' else 'f'; w = float(spec[1:]) if kind != 'f' else 0
    def openr(sq, val, qq):
        if kind == 'f': return val / (2 * sq * 1.0), 0.0, 1e30          # full range: x=L/s, y=L*s (sa=0, sb=inf)
        sa, sb = sq * math.sqrt(1 - w), sq * math.sqrt(1 + w)
        x0, y0 = (1 / sq - 1 / sb), (sq - sa); return val / (x0 * qq + y0), sa, sb
    out = np.zeros(N); L, sa, sb = openr(sp[0], V, q[0]); last = -1e18; nre = 0
    X, Y = xy(L, sp[0], sa, sb)
    for i in range(N):
        x0, x1 = sp[i], s[i]; lo, hi = min(x0, x1), max(x0, x1)
        if hi > sa and lo < sb:
            c0, c1 = min(max(x0, sa), sb), min(max(x1, sa), sb)
            fr = abs(c1 - c0) / max(hi - lo, 1e-300); fe = feev[i] * fr * L / (Lseg[i] + L)
        else: fe = 0.0
        X1, Y1 = xy(L, x1, sa, sb); out[i] = (X1 - X) * q[i] + (Y1 - Y) + fe; X, Y = X1, Y1
        if kind == 'r' and SEND[i] and not (sa <= x1 <= sb) and T[i] - last >= 3600:
            val = X * q[i] + Y; out[i] -= 0.0005 * val / 2; L, sa, sb = openr(x1, val, q[i]); X, Y = xy(L, x1, sa, sb); last = T[i]; nre += 1
    return out / V, nre                                           # fraction of $1M
def tstat(x): return x.mean() / x.std(ddof=1) * math.sqrt(len(x))
def kurt(x): z = (x - x.mean()) / x.std(); return (z ** 4).mean()
pi, pdirs = passages(HB); K = max(1, len(pi) // ND)
ep = np.zeros(N, int); ep[pi[K - 1::K][:-1] + 1] = 1; ep = np.cumsum(ep); NT = ep.max() + 1
rev = (pdirs[1:] != pdirs[:-1]).mean()
cf = np.cumsum(feev); epv = np.minimum((cf / cf[-1] * ND).astype(int), ND - 1)
be = np.where(BEND)[0]; pb = s[be] ** 2 / (q[be] if REF != 'one' else 1); dev = np.abs(np.log(pb))
runs = np.diff(np.concatenate([[0], (dev > 0.01).astype(int), [0]])); st_, en_ = np.where(runs == 1)[0], np.where(runs == -1)[0]
dur = T[be[np.minimum(en_, len(be) - 1)]] - T[be[st_]] if len(st_) else np.array([0.0])
print(f"block-end prices more than 1% from reference: {(dev>0.01).sum()} of {len(be)} blocks, {len(st_)} episodes, duration median {np.median(dur):.0f}s p90 {np.percentile(dur,90):.0f}s max {dur.max():.0f}s")
print(f"segments {N}, days {ND}; passages h={HB*1e4:g}bp: {len(pi)}, reversal ratio {rev:.3f} (0.5 = random walk); tick epoch = {K} passages ({NT} epochs)")
for hb in (1, 2, 5, 10, 20, 50):
    _, dd = passages(hb * 1e-4)
    ii, _ = passages(hb * 1e-4)
    if len(dd) > 50:
        u = np.r_[True, ii[1:] != ii[:-1]]; ev = dd[u]
        print(f"   reversal ratio h={hb:>2}bp: per passage {(dd[1:] != dd[:-1]).mean():.3f} (n={len(dd)}); per block event {(ev[1:] != ev[:-1]).mean():.3f} (n={len(ev)})")
streams = [stream('f')] + [stream(sp_) for sp_ in specs]; names = ['full range'] + specs
tw = streams[0][0]
print(f"\n{'strategy':12s} {'moves':>5s} {'hedged APR':>10s} {'excess APR':>10s} | {'t clock':>7s} {'kurt':>6s} | {'t tick':>7s} {'kurt':>6s} | {'t volume':>8s} {'kurt':>6s}")
yrs = (T[-1] - T[0]) / 86400 / 365
E_day = []; E_tick = []
for (o, nre), nm in zip(streams, names):
    e = o - tw; ed = np.bincount(days, weights=e, minlength=ND); et = np.bincount(ep, weights=e, minlength=NT)
    E_day.append(np.bincount(days, weights=o, minlength=ND)); E_tick.append(np.bincount(ep, weights=o, minlength=NT))
    if nm == 'full range': print(f"{nm:12s} {nre:5d} {o.sum()/yrs*100:10.2f} {'-':>10s} |"); continue
    ev = np.bincount(epv, weights=e, minlength=ND)
    print(f"{nm:12s} {nre:5d} {o.sum()/yrs*100:10.2f} {e.sum()/yrs*100:10.2f} | {tstat(ed):7.2f} {kurt(ed):6.1f} | {tstat(et):7.2f} {kurt(et):6.1f} | {tstat(ev):8.2f} {kurt(ev):6.1f}")
# universal LP: exponential weights over experts on per-epoch hedged returns (no switching cost)
for lab, E in (('daily', np.array(E_day)), ('tick', np.array(E_tick))):
    k, n = E.shape; best = E.sum(1).max(); rng = np.abs(E).max()
    for eta in (1e2, 1e3, 1e4, 1e5):
        cum = np.zeros(k); tot = 0.0
        for j in range(n):
            w = np.exp(eta * (cum - cum.max())); w /= w.sum(); tot += (w * E[:, j]).sum(); cum += E[:, j]
        print(f"universal LP ({lab}, eta {eta:g}): hedged APR {tot/yrs*100:.2f}%  vs best expert {best/yrs*100:.2f}%  vs full range {E[0].sum()/yrs*100:.2f}%")
        CB = float(os.environ.get('SWCOSTBP', 1)) * 1e-4; GAS = float(os.environ.get('GASUSD', 20)) / 1e6
        for th in (0.0, 0.05, 0.2):
            cum = np.zeros(k); tot = 0.0; wc = np.ones(k) / k; moves = 0; cost = 0.0
            for j in range(n):
                w = np.exp(eta * (cum - cum.max())); w /= w.sum(); dw = np.abs(w - wc).sum()
                if dw > th: cost += GAS + CB * dw / 2; wc = w; moves += 1
                tot += (wc * E[:, j]).sum(); cum += E[:, j]
            print(f"      with switching cost {CB*1e4:g}bp + ${GAS*1e6:g}/move, threshold {th}: hedged APR {(tot-cost)/yrs*100:.2f}%  ({moves} moves, cost {cost/yrs*100:.2f}%/yr)")
