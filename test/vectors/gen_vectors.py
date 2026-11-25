# makes one json file per table here in test/vectors, read by test/Differential.t.sol
# the point: this file re-derives the maths on its own (python ints, no solidity code involved)
# so if Wealth/Score ever drift from the formulas the test fails. run: python3 -I gen_vectors.py
import json, math, os, random

WAD = 10**18
Q96 = 1 << 96
B = 5 * 10**15          # clip / stop, 0.5%
CAP = 50 * WAD
W0 = 10**16             # 1%

rnd = random.Random(2511)

def wealth_step(w, x, c):
    xc = max(x, -B)
    f = WAD + (c * xc) // B          # python // floors, same as the contract's floorDiv
    return min((w * f) // WAD, CAP)

def logu(lo, hi):
    return int(math.exp(rnd.uniform(math.log(lo), math.log(hi))))

def heavy_x():
    # student-t-ish with fat tails, roughly what the replays look like
    df = 2.2
    z = rnd.gauss(0, 1) / math.sqrt(rnd.gammavariate(df / 2, 2) / df)
    return int((z * 0.003 + rnd.gauss(0, 0.001)) * WAD)

C_CHOICES = [0, WAD // 20, WAD // 10, WAD // 2, WAD]
def rand_c():
    return rnd.choice(C_CHOICES) if rnd.random() < 0.7 else rnd.randint(0, WAD)

out = {}

# single steps, any wealth
rows = []
for _ in range(3000):
    w = rnd.choice([0, WAD, CAP, rnd.randint(0, CAP), logu(10**6, CAP)])
    x = rnd.choice([heavy_x(), rnd.randint(-WAD // 2, WAD // 2), -B, -B - 1, B, 0])
    c = rand_c()
    rows.append((w, x, c, wealth_step(w, x, c)))
out["step"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["w", "x", "c", "out"])}

# whole paths: also checks the loss floor (the floorcheck.py claim) on the solidity side
ps, px, pc, pw = [], [], [], []
for _ in range(200):
    n = rnd.randint(2, 50)
    w = WAD
    for i in range(n):
        x = heavy_x(); c = rand_c()
        w = wealth_step(w, x, c)
        ps.append(1 if i == 0 else 0); px.append(x); pc.append(c); pw.append(w)
out["path"] = {"start": [str(v) for v in ps], "x": [str(v) for v in px], "c": [str(v) for v in pc], "w": [str(v) for v in pw]}

# price ratio
rows = []
for _ in range(1500):
    then = logu(10**12, 2**150)
    now = min(int(then * math.exp(rnd.uniform(-6.9, 6.9))), 2**160 - 1)
    r = now * WAD // then
    rows.append((now, then, r * r // WAD))
out["ratio"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["now", "then", "out"])}

# hedged return
rows = []
for _ in range(1500):
    ns = logu(10**6, 10**30)
    ne = int(ns * rnd.uniform(0.2, 3.0))
    d = rnd.choice([0, WAD, rnd.randint(0, WAD)])
    ratio = int(math.exp(rnd.uniform(math.log(0.1), math.log(10))) * WAD)
    ret = ne * WAD // ns - WAD
    h = ret - (d * (ratio - WAD)) // WAD
    rows.append((ns, d, ne, ratio, h))
out["hedged"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["ns", "d", "ne", "ratio", "out"])}

# executed fraction
rows = []
for _ in range(1500):
    w = rnd.choice([0, WAD, CAP, rnd.randint(0, CAP)])
    allow = W0 * w // WAD
    cw = rnd.choice([0, allow, allow // 2, 2 * allow, rnd.randint(0, 3 * allow + 1)])
    c = 0 if allow == 0 else min(cw * WAD // allow, WAD)
    rows.append((cw, w, c))
out["frac"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["candw", "w", "out"])}

# value of a range at the outside price (uniswap's amount maths, written out again)
def tick_sqrt(t):
    return int(Q96 * math.exp(math.log(1.0001) * t / 2))

rows = []
for _ in range(1500):
    L = logu(10**6, 10**30)
    ta = rnd.randint(-100000, 99000)
    tb = ta + rnd.choice([60, 120, 600, 6000, 40000, rnd.randint(60, 40000)])
    a, b = tick_sqrt(ta), tick_sqrt(tb)
    tr = rnd.choice([rnd.randint(ta - 20000, tb + 20000), ta, tb, (ta + tb) // 2])
    r = tick_sqrt(tr)
    if not (0 < a < b < 2**160 and 0 < r < 2**160):
        continue
    s = min(max(r, a), b)
    x = (((L << 96) * (b - s)) // b) // s
    y = (L * (s - a)) // Q96
    t0 = ((x * r) // Q96) * r // Q96
    v = t0 + y
    d = 0 if v == 0 else t0 * WAD // v
    rows.append((L, a, b, r, v, t0, d))
out["value"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["L", "a", "b", "r", "v", "t0", "d"])}


# liquidity bought by a pair of amounts (uniswap's LiquidityAmounts formula, again written out by hand)
def l0(a0, sa, sb): return (a0 * ((sa * sb) // Q96)) // (sb - sa)
def l1(a1, sa, sb): return (a1 * Q96) // (sb - sa)
rows = []
while len(rows) < 1500:
    ta = rnd.randint(-100000, 99000)
    tb = ta + rnd.choice([60, 600, 6000, 40000, rnd.randint(60, 60000)])
    a, b = tick_sqrt(ta), tick_sqrt(tb)
    tp = rnd.choice([rnd.randint(ta - 20000, tb + 20000), ta, tb, (ta + tb) // 2])
    p = tick_sqrt(tp)
    if not (0 < a < b < 2**160 and 0 < p < 2**160):
        continue
    a0 = logu(10**3, 10**30); a1 = logu(10**3, 10**30)
    if p <= a: lq = l0(a0, a, b)
    elif p < b: lq = min(l0(a0, p, b), l1(a1, a, p))
    else: lq = l1(a1, a, b)
    if lq >= 2**128:
        continue
    rows.append((p, a, b, a0, a1, lq))
out["liq"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["p", "a", "b", "a0", "a1", "out"])}

# dollar gain (not clipped)
rows = []
for _ in range(800):
    nav = logu(10**6, 10**30)
    x = rnd.choice([heavy_x(), rnd.randint(-WAD, WAD)])
    rows.append((nav, x, (nav * x) // WAD))
out["dollar"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["nav", "x", "out"])}

# excess over the best control
rows = []
for _ in range(800):
    hc, hf, ho, hi = (rnd.randint(-10**17, 10**17) for _ in range(4))
    has = rnd.randint(0, 1)
    best = max(hf, ho, hi) if has else max(hf, ho)
    rows.append((hc, hf, ho, hi, has, hc - best))
out["excess"] = {k: [str(r[i]) for r in rows] for i, k in enumerate(["hc", "hf", "ho", "hi", "has", "out"])}

here = os.path.dirname(os.path.abspath(__file__))
for name, table in out.items():   # one file per table, a single big file runs the test out of memory
    json.dump(table, open(os.path.join(here, name + ".json"), "w"))
print({k: len(next(iter(v.values()))) for k, v in out.items()})
