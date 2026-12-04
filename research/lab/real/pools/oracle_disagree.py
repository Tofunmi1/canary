"""Oracle disagreement (research prototype). usage: python3 -I oracle_disagree.py KLINE_DIR
Question: how far apart are a Chainlink-style push feed (0.5% deviation / 1 h heartbeat) and a 30-minute TWAP of the true price, when nobody is manipulating anything?
That structural gap is the floor for the Degraded threshold tau: set tau below it and Normal mode flaps; set it far above and a manipulation up to tau goes unseen.
Inputs: Binance 1-minute closes (ETHUSDT, BTCUSDT) for the three 181-day windows.  The feed is rebuilt from them: it posts the 1-minute close whenever the price has moved
>= 0.5% since the last post or 3600 s have passed (zero latency, so real staleness is slightly worse).  The TWAP is the geometric mean of the last 30 one-minute closes,
a proxy for an on-chain tick-cumulative TWAP.  NOT measured here: the CEX-to-DEX basis of the real second pool (add it as a margin on tau), and the real feed's latency."""
import sys, glob, zipfile, io, numpy as np, os
KD = sys.argv[1]
WIN = {'bull (rising)': ('2025-04-30', '2025-10-26'), 'gap (crash)': ('2025-10-27', '2026-04-26'), 'main (falling)': ('2026-05-20', '2026-11-16')}
def load(sym):
    T = []; C = []
    for f in sorted(glob.glob(os.path.join(KD, f'{sym}-1m-*.zip'))):
        with zipfile.ZipFile(f) as z:
            for n in z.namelist():
                a = np.genfromtxt(io.BytesIO(z.read(n)), delimiter=',', usecols=(0, 4))
                T.append(a[:, 0]); C.append(a[:, 1])
    t = np.concatenate(T); c = np.concatenate(C); o = np.argsort(t); t, c = t[o], c[o]
    t = np.where(t > 1e14, t / 1e6, t / 1e3)   # microseconds (2025+ files) or milliseconds -> seconds
    return t, c
def day(s): return np.datetime64(s).astype('datetime64[s]').astype(float)
def feed(c, dev=0.005, hb=60):          # indices in minutes
    f = np.empty(len(c)); age = np.zeros(len(c)); last = c[0]; lt = 0
    for i in range(len(c)):
        if abs(c[i] / last - 1) >= dev or i - lt >= hb: last = c[i]; lt = i
        f[i] = last; age[i] = i - lt
    return f, age
def runs(mask):
    d = np.diff(np.concatenate([[0], mask.astype(int), [0]])); s = np.where(d == 1)[0]; e = np.where(d == -1)[0]; return e - s
TAUS = [25, 50, 75, 100, 150, 200]
for sym in ('ETHUSDT', 'BTCUSDT'):
    t, c = load(sym); print(f"\n=== {sym}: {len(c)} one-minute closes")
    for w, (a, b) in WIN.items():
        m = (t >= day(a)) & (t < day(b) + 86400); cc = c[m]
        if len(cc) < 1000: print(w, 'no data'); continue
        f, age = feed(cc); lp = np.log(cc); cs = np.concatenate([[0], np.cumsum(lp)]); tw = np.full(len(cc), np.nan)
        for i in range(29, len(cc)): tw[i] = np.exp((cs[i + 1] - cs[i - 29]) / 30)
        d = np.abs(f / tw - 1) * 1e4; d = d[~np.isnan(d)]
        q = np.percentile(d, [50, 90, 99, 99.9]); print(f"{w:15s} minutes {len(cc):7d} | feed-vs-TWAP30 gap bp: median {q[0]:5.1f}, p90 {q[1]:5.1f}, p99 {q[2]:6.1f}, p99.9 {q[3]:6.1f}, max {d.max():6.1f} | feed age max {age.max():.0f} min, posts/day {np.sum(np.diff(f)!=0)/(len(cc)/1440):.1f}")
        row = []
        for tau in TAUS:
            mk = d > tau; r = runs(mk); row.append(f"{tau}bp: {mk.mean()*100:5.2f}% time, {len(r):3d} eps, longest {r.max() if len(r) else 0:4d} min")
        print("    " + " | ".join(row[:3])); print("    " + " | ".join(row[3:]))
