"""Build-time research, 2026-11-25 (part 5).
A. Poke timing game: how much can choosing the poke moment (a different reference price within a few minutes) change a sleeve's excess score?
B. Second price source: can the POOL's own spot detect a bad feed, with no TWAP pool? (Binance 1-minute proxy, same feed rebuild as oracle_disagree.py)
usage: python3 -I extra_research.py KLINE_DIR"""
import sys, glob, zipfile, io, os, math, numpy as np
KD = sys.argv[1]
# ---------------------------------------------------------------- A. timing sensitivity of the excess score
print("=== A. Poke timing: change in a sleeve's excess score if the reference at epoch end differs by eps (poker picks the moment) ===")
smin, smax = 1.0001 ** (-443610), 1.0001 ** 443610
def amounts(L, a, b, s): s = min(max(s, a), b); return L * (1 / s - 1 / b), L * (s - a)
def val(L, a, b, s): x, y = amounts(L, a, b, s); return x * s * s + y
def hed(v0, d0, v1, r): return (v1 / v0 - 1) - d0 * (r - 1)
TV0 = val(1, smin, smax, 1.0); TD0 = amounts(1, smin, smax, 1.0)[0] / TV0
def excess(a, b, move):
    s = math.sqrt(1 + move); v0 = val(1, a, b, 1.0); d0 = amounts(1, a, b, 1.0)[0] / v0
    hc = hed(v0, d0, val(1, a, b, s), s * s); ht = hed(TV0, TD0, val(1, smin, smax, s), s * s); return hc - ht
print("excess x of a centred sleeve (no fees) after the price moved by m over the epoch, and the change in x when the reference differs by eps (bp of the sleeve's value)")
print(f"{'range w':>8s} | {'epoch move m':>12s} | {'x at m':>9s} | " + " | ".join(f"eps {e*100:g}%" for e in (0.001, 0.003, 0.01)))
for w in (0.01, 0.05, 0.2):
    a, b = math.exp(-w / 2), math.exp(w / 2)
    for m in (0.005, 0.02, 0.05):
        x0 = excess(a, b, m); row = " | ".join(f"{(excess(a,b,m*(1)+e*(1+m))-x0)*1e4:7.2f}bp" for e in (0.001, 0.003, 0.01))
        print(f"{w:8.2f} | {m*100:11.1f}% | {x0*1e4:7.1f}bp | {row}")
print("compare: the clip b = 50 bp; one daily excess sigma is about 30 bp; a 5-minute move of the market is typically 10 to 30 bp (eps)")

# ---------------------------------------------------------------- B. can the pool's own spot flag a bad feed?
print("\n=== B. |pool spot / feed - 1| in normal operation, bp (the quantity a pool-based disagreement check would watch) ===")
def load(sym):
    T = []; C = []
    for f in sorted(glob.glob(os.path.join(KD, f'{sym}-1m-*.zip'))):
        with zipfile.ZipFile(f) as z:
            for n in z.namelist():
                a = np.genfromtxt(io.BytesIO(z.read(n)), delimiter=',', usecols=(0, 4)); T.append(a[:, 0]); C.append(a[:, 1])
    t = np.concatenate(T); c = np.concatenate(C); o = np.argsort(t); t, c = t[o], c[o]; t = np.where(t > 1e14, t / 1e6, t / 1e3); return t, c
def day(s): return np.datetime64(s).astype('datetime64[s]').astype(float)
WIN = {'rising': ('2025-04-30', '2025-10-26'), 'crash': ('2025-10-27', '2026-04-26'), 'falling': ('2026-05-20', '2026-11-16')}
def feed(c, dev=0.005, hb=60):
    f = np.empty(len(c)); last = c[0]; lt = 0
    for i in range(len(c)):
        if abs(c[i] / last - 1) >= dev or i - lt >= hb: last = c[i]; lt = i
        f[i] = last
    return f
def pool_spot(c, fee):
    s = np.empty(len(c)); cur = c[0]
    for i in range(len(c)):
        if cur < c[i] / (1 + fee): cur = c[i] / (1 + fee)
        elif cur > c[i] * (1 + fee): cur = c[i] * (1 + fee)
        s[i] = cur
    return s
for sym in ('ETHUSDT', 'BTCUSDT'):
    t, c = load(sym); M = []; F = []
    for w, (a, b) in WIN.items():
        m = (t >= day(a)) & (t < day(b) + 86400); cc = c[m]
        if len(cc) < 1000: continue
        M.append(cc); F.append(feed(cc))
    print(f"\n{sym}")
    for fee, lab in ((5, '0.05% pool'), (30, '0.30% pool')):
        d = np.concatenate([np.abs(pool_spot(cc, fee / 1e4) / f - 1) * 1e4 for cc, f in zip(M, F)])
        print(f"  {lab}: median {np.median(d):5.1f}  p99 {np.percentile(d,99):6.1f}  p99.99 {np.percentile(d,99.99):6.1f}  max {d.max():6.1f}   share of minutes above 100 bp: {np.mean(d>100)*100:.4f}%, above 150 bp: {np.mean(d>150)*100:.4f}%, above 200 bp: {np.mean(d>200)*100:.4f}%")
print("\ninjected feed fault: the feed posts a price 3% too high for 10 minutes while the market is unchanged; the pool follows the market")
t, c = load('ETHUSDT'); m = (t >= day('2026-05-20')) & (t < day('2026-11-16') + 86400); cc = c[m][:20000]
f = feed(cc); bad = f.copy(); bad[10000:10010] *= 1.03
for fee in (5, 30):
    sp = pool_spot(cc, fee / 1e4); dev = np.abs(sp / bad - 1) * 1e4
    print(f"  {fee} bp pool: deviation during the fault: min {dev[10000:10010].min():.0f} bp, max {dev[10000:10010].max():.0f} bp; flagged at tau = 200 bp in {np.sum(dev[10000:10010] > 200)}/10 minutes; normal-time max in the same data {np.max(np.concatenate([dev[:10000], dev[10010:]])):.0f} bp")
print("Done.")
