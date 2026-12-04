"""Build-time research, 2026-11-25 (part 3): inputs for six owner decisions.
usage: python3 -I decisions_research.py KLINE_DIR
 A. gap-loss definitions across ranges and positions (analytic)
 B. deposit pricing at a lagging reference price: how big is the lag, and what guard width keeps extraction small (Binance 1-minute proxy, same feed rebuild as oracle_disagree.py)
 C. what a curator rebalance actually costs (conversion cost per strategy from the replay summaries) -> leak limit and bond sizing"""
import sys, glob, zipfile, io, os, json, math, numpy as np
KD = sys.argv[1]

# ------------------------------------------------------------------ A. gap-loss definitions
print("=== A. Gap-loss definitions, G = 20% (loss as % of the sleeve's own value) ===")
SQ_UP, SQ_DN = math.sqrt(1.2), math.sqrt(0.8)
smin, smax = 1.0001 ** (-443610), 1.0001 ** 443610
def amounts(L, a, b, s): s = min(max(s, a), b); return L * (1 / s - 1 / b), L * (s - a)
def val(L, a, b, s): x, y = amounts(L, a, b, s); return x * s * s + y
def hed(v0, d0, v1, r): return (v1 / v0 - 1) - d0 * (r - 1)
TV0 = val(1, smin, smax, 1.0); TD0 = amounts(1, smin, smax, 1.0)[0] / TV0
def defs(a, b):
    v0 = val(1, a, b, 1.0); d0 = amounts(1, a, b, 1.0)[0] / v0
    own = 0; trel = 0; raw = 0
    for g in (SQ_UP, SQ_DN):
        r = g * g
        hc = hed(v0, d0, val(1, a, b, g), r); ht = hed(TV0, TD0, val(1, smin, smax, g), r)
        own = max(own, -hc); trel = max(trel, ht - hc)
        raw = max(raw, (val(1, smin, smax, g) / TV0 - 1) - (val(1, a, b, g) / v0 - 1))   # raw (unhedged) shortfall against the reserve
    return d0, own, trel, raw
print("centred ranges (price at the middle), half-width w in log price:")
print(f"{'w':>6s} | {'delta':>5s} | {'own hedged':>10s} | {'hedged vs twin (slice)':>22s} | {'raw vs reserve':>14s}")
for w in (0.002, 0.01, 0.05, 0.1, 0.2, 0.4, 0.8):
    a, b = math.exp(-w / 2), math.exp(w / 2); d0, o, t, r = defs(a, b)
    print(f"{w:6.3f} | {d0:5.2f} | {o*100:9.2f}% | {t*100:21.2f}% | {r*100:13.2f}%")
print("\noff-centre ranges, half-width w = 0.1, the price sits at relative position p inside the range (p=0 lower edge, 1 upper edge):")
print(f"{'p':>5s} | {'delta':>5s} | {'own hedged':>10s} | {'hedged vs twin':>14s} | {'raw vs reserve':>14s}")
w = 0.1
for p in (0.0, 0.1, 0.25, 0.5, 0.75, 0.9, 1.0):
    lo = math.exp(-w / 2) ; hi = math.exp(w / 2); span = hi - lo
    # shift range so that price 1.0 sits at relative position p
    a = 1.0 - p * span; b = a + span; d0, o, t, r = defs(math.sqrt(a), math.sqrt(b)) if False else defs(math.sqrt(a), math.sqrt(b))
    print(f"{p:5.2f} | {d0:5.2f} | {o*100:9.2f}% | {t*100:13.2f}% | {r*100:13.2f}%")
print("\nceiling on a sleeve's size under a budget B (fraction of pool) = B / loss, capped at 1")
for name, B in (("candidate, 0.05% of pool", 0.0005), ("incumbent, 2% of pool", 0.02)):
    print(f"  {name}:")
    for w in (0.01, 0.05, 0.2, 0.8):
        a, b = math.exp(-w / 2), math.exp(w / 2); d0, o, t, r = defs(a, b)
        print(f"    w={w:5.2f}: own {min(1,B/o)*100:6.2f}%  twin-relative {min(1,B/t)*100:6.2f}%  raw {min(1,B/r)*100:6.2f}%")

# ------------------------------------------------------------------ B. deposit pricing at a lagging reference
print("\n=== B. Deposit/withdraw pricing at the reference price: lag of the reference behind the market (Binance 1-minute proxy) ===")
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
GUARDS = (10, 20, 30, 50, 100, 200)
for sym in ('ETHUSDT', 'BTCUSDT'):
    t, c = load(sym); rows = {}
    for w, (a, b) in WIN.items():
        m = (t >= day(a)) & (t < day(b) + 86400); cc = c[m]
        if len(cc) < 1000: continue
        f = feed(cc); lag = np.abs(cc / f - 1) * 1e4
        rows[w] = (cc, f, lag)
    allag = np.concatenate([r[2] for r in rows.values()])
    print(f"\n{sym}: |market / reference - 1| over all three windows, bp: median {np.median(allag):.1f}, p90 {np.percentile(allag,90):.1f}, p99 {np.percentile(allag,99):.1f}, max {allag.max():.1f}")
    for fee, label in ((5, '0.05% pool'), (30, '0.30% pool')):
        print(f"  pool spot inside the no-arbitrage band of {fee} bp ({label}); guard = |pool spot / reference - 1| <= X")
        print(f"  {'X (bp)':>7s} | {'deposits allowed (share of time)':>32s} | {'worst market-vs-reference lag while allowed (p99 / max, bp)':>60s}")
        for X in GUARDS:
            ok = []; lagok = []
            for w, (cc, f, lag) in rows.items():
                sp = pool_spot(cc, fee / 1e4); g = np.abs(sp / f - 1) * 1e4; mk = g <= X; ok.append(mk); lagok.append(lag[mk])
            ok = np.concatenate(ok); lg = np.concatenate(lagok)
            print(f"  {X:7d} | {ok.mean()*100:31.1f}% | {np.percentile(lg,99) if len(lg) else float('nan'):28.1f} / {lg.max() if len(lg) else float('nan'):6.1f}")

# ------------------------------------------------------------------ C. what a rebalance costs
print("\n=== C. Conversion (rebalance) cost per strategy, APR points over 181 days, from the replay decomposition ===")
fam = {}
for f in sorted(glob.glob('sum_*_v2.json')):
    d = json.load(open(f))
    if d['swaps_per_day'] < 100 or d['fees_usd_per_day'] < 1000: continue
    for k, v in d['strategies'].items():
        if k == 'full' or 'dec' not in v: continue
        fam.setdefault(k.split()[0], []).append(v['dec']['cost'])
for k, v in fam.items():
    v = np.array(v); print(f"  {k:9s}: n={len(v):3d}  conversion cost APR pts: median {np.median(v):5.2f}, p90 {np.percentile(v,90):5.2f}, max {v.max():5.2f}   (per day, p90: {np.percentile(v,90)/365:.4f} pts = {np.percentile(v,90)/365*100:.1f} bp of the sleeve)")
act = np.concatenate([np.array(v) for k, v in fam.items() if k != 'static'])
print(f"  active strategies pooled: p50 {np.percentile(act,50):.2f}, p90 {np.percentile(act,90):.2f}, p99 {np.percentile(act,99):.2f} APR pts -> per day p99 {np.percentile(act,99)/365*100:.1f} bp of the sleeve's value")
print("Done.")

# ------------------------------------------------------------------ B2. a feed-AGE guard instead of (or with) a spot guard
print("\n=== B2. Deposit guard on the age of the reference (minutes since the feed last posted), same proxy ===")
def feed_age(c, dev=0.005, hb=60):
    f = np.empty(len(c)); age = np.zeros(len(c)); last = c[0]; lt = 0
    for i in range(len(c)):
        if abs(c[i] / last - 1) >= dev or i - lt >= hb: last = c[i]; lt = i
        f[i] = last; age[i] = i - lt
    return f, age
AGES = (1, 2, 5, 10, 15, 30, 60)
for sym in ('ETHUSDT', 'BTCUSDT'):
    t, c = load(sym); L = []; A = []
    for w, (a, b) in WIN.items():
        m = (t >= day(a)) & (t < day(b) + 86400); cc = c[m]
        if len(cc) < 1000: continue
        f, age = feed_age(cc); L.append(np.abs(cc / f - 1) * 1e4); A.append(age)
    L = np.concatenate(L); A = np.concatenate(A)
    print(f"\n{sym}:  guard = feed age <= X minutes")
    print(f"  {'X (min)':>8s} | {'deposits allowed (share of time)':>32s} | lag while allowed: median / p99 / max (bp)")
    for X in AGES:
        mk = A <= X; lg = L[mk]
        print(f"  {X:8d} | {mk.mean()*100:31.1f}% | {np.median(lg):6.1f} / {np.percentile(lg,99):6.1f} / {lg.max():6.1f}")
print("Done (B2).")

# ------------------------------------------------------------------ B3. conservative deposit pricing: min over {reference, pool spot}
print("\n=== B3. Value an attacker can extract per deposit (bp of the deposit), pool half in token0 (delta 0.5) ===")
print("baseline: shares priced at the reference only -> edge ~ 0.5 x |market/reference - 1| (the attacker picks the token mix for either sign)")
print("conservative: mint the SMALLER of the share counts priced at the reference and at the pool's own spot -> edge ~ 0.5 x min(|market/ref-1|, |market/spot-1|) when the signs agree, else 0")
for sym in ('ETHUSDT', 'BTCUSDT'):
    t, c = load(sym); M = []; R = []
    for w, (a, b) in WIN.items():
        m = (t >= day(a)) & (t < day(b) + 86400); cc = c[m]
        if len(cc) < 1000: continue
        M.append(cc); R.append(feed(cc))
    Mk = np.concatenate(M); Rf = np.concatenate(R)
    print(f"\n{sym}")
    base = 0.5 * np.abs(Mk / Rf - 1) * 1e4
    print(f"  baseline (reference only):            median {np.median(base):5.1f}  p90 {np.percentile(base,90):5.1f}  p99 {np.percentile(base,99):5.1f}  max {base.max():5.1f}")
    for fee, label in ((5, '0.05% pool'), (30, '0.30% pool')):
        Sp = np.concatenate([pool_spot(cc, fee / 1e4) for cc in M])
        e1 = Mk / Rf - 1; e2 = Mk / Sp - 1
        same = np.sign(e1) == np.sign(e2)
        edge = np.where(same, 0.5 * np.minimum(np.abs(e1), np.abs(e2)), 0.0) * 1e4
        print(f"  conservative, {label}:        median {np.median(edge):5.1f}  p90 {np.percentile(edge,90):5.1f}  p99 {np.percentile(edge,99):5.1f}  max {edge.max():5.1f}")
print("Done (B3).")
