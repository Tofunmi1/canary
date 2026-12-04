"""Canary research replay: can any curator win, does the two-speed judge rank them right, and how fast does trust accrue.
usage: python3 -I judge.py swaps_exact.json REF [ref.npz] [out.json]
  REF = bin (Binance 1s npz; ETH/USDC) or one (stables, fair price 1). env: BLOCKTS (real block timestamps, required),
  HBP (passage size in bp), COSTBP (extra swap cost on conversions, bp), GASUSD, KIND (eth|stable)
Design: each strategy is simulated once (decisions use only the pool price and causal volatility estimates at swap
ends); its per-segment holdings and fees are then marked two ways from the same path:
  truth  = hedged P&L marked to the reference price (continuous hedge)
  pool   = hedged P&L marked to the pool's own price (what an oracle-free, pool-native meter sees)
and scored by four judges: truth, pool, rule B (Canary's daily endpoint score with one hedge per day, oracle only at
day ends) and two-speed (pool score per day plus a slow correction: the running mean of rule B minus pool)."""
import sys, os, json, math
import numpy as np

path, REF = sys.argv[1], sys.argv[2]
refpath = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != '-' else None
outpath = sys.argv[4] if len(sys.argv) > 4 else None
KIND = os.environ.get('KIND', 'eth' if REF == 'bin' else 'stable')
HB = float(os.environ.get('HBP', '10' if KIND == 'eth' else '1')) * 1e-4
EXTRA = float(os.environ.get('COSTBP', '1' if KIND == 'eth' else '0.1')) * 1e-4
# token1 units: USD1 = USD per whole token1, DEC1 = token1 decimals (defaults: USDC)
USD1 = float(os.environ.get('USD1', '1')); DEC1 = int(os.environ.get('DEC1', '6'))
GAS = float(os.environ.get('GASUSD', '5')) / USD1 * 10 ** DEC1   # gas per action, token1 raw
V0 = 1e6 / USD1 * 10 ** DEC1                                      # $1M per strategy, token1 raw
DEC = int(os.environ.get('DEC', '-12'))       # raw pool price = reference * 10^DEC  (dec1 - dec0)
INV = os.environ.get('INV', '0') == '1'       # reference quotes token0 in token1's opposite direction
REF2 = os.environ.get('REF2')                 # cross pairs: reference = REF / REF2

# ---------------------------------------------------------------- data
d = json.load(open(path)); R = d['rows']
blk = np.array([r[0] for r in R], float); idx = np.array([r[1] for r in R], float)
bt = np.array(json.load(open(os.environ['BLOCKTS'])), float)
T = np.interp(blk, bt[:, 0], bt[:, 1])
s = np.array([r[4] for r in R], float) / 2.0 ** 96
a0 = np.array([r[2] for r in R], float); a1 = np.array([r[3] for r in R], float)
Lseg = np.array([r[5] for r in R], float); fee = np.array([r[7] for r in R], float) / 1e6
if REF == 'bin':
    z = np.load(refpath); rt, rc = z['t'].astype(float), z['c']
    if REF2:
        z2 = np.load(REF2); rc = rc / np.interp(rt, z2['t'].astype(float), z2['c'])
    if INV: rc = 1 / rc
    keep = (T >= rt[0]) & (T <= rt[-1])
else:
    keep = np.ones(len(T), bool)
keep &= (blk >= float(os.environ.get('BLKMIN', 0))) & (blk <= float(os.environ.get('BLKMAX', 1e12)))
sl = np.where(keep)[0]
blk, idx, T, s, a0, a1, Lseg, fee = blk[sl], idx[sl], T[sl], s[sl], a0[sl], a1[sl], Lseg[sl], fee[sl]
sp = np.concatenate([[s[0]], s[:-1]]); N = len(s); p = s * s
FEEFAC = os.environ.get('FEEFAC')              # dynamic-fee counterfactual: per-segment multiplier on the fee income (flow.py DUMP)
if FEEFAC:
    _fac = np.load(FEEFAC); assert len(_fac) == N, (len(_fac), N); fee = fee * _fac
SEND = np.r_[(blk[1:] != blk[:-1]) | (idx[1:] != idx[:-1]), True]
BEND = np.r_[blk[1:] != blk[:-1], True]
if REF == 'bin':
    q = np.interp(T, rt, rc) * 10.0 ** DEC
    # remove the slow USDT/USDC basis (hourly median of log pool/ref) so only fast deviations remain
    g = np.log(p / q); hb = ((T - T[0]) // 3600).astype(int)
    med = np.array([np.median(g[hb == h]) if (hb == h).any() else np.nan for h in range(hb.max() + 1)])
    ok = ~np.isnan(med); q = q * np.exp(np.interp(T, np.arange(len(med))[ok] * 3600 + 1800 + T[0], med[ok]))
else:
    q = np.ones(N)
fin0 = np.where(a0 > 0, a0 * fee / (1 - fee), 0.0); fin1 = np.where(a1 > 0, a1 * fee / (1 - fee), 0.0)
DAY = 86400; day = ((T - T[0]) // DAY).astype(int); ND = day.max() + 1; YRS = (T[-1] - T[0]) / DAY / 365
print(f"{os.path.basename(path)}: {N} segments, {ND} days, price {p[0]*10.0**-DEC if KIND=='eth' else p[0]:.6g} -> {p[-1]*10.0**-DEC if KIND=='eth' else p[-1]:.6g}; reference at start {q[0]*10.0**-DEC:.6g}")

# ---------------------------------------------------------------- causal volatility (pool block-end prices)
be = np.where(BEND)[0]; lp = np.log(p[be]); tb = T[be]
def ewvar(half):
    out = np.zeros(len(be)); v = None; lam = math.log(2) / half
    for k in range(1, len(be)):
        dt = max(tb[k] - tb[k - 1], 1.0); r2 = (lp[k] - lp[k - 1]) ** 2 / dt
        v = r2 if v is None else v + (1 - math.exp(-lam * dt)) * (r2 - v); out[k] = v
    out[0] = out[1]; return out
pos = np.searchsorted(be, np.arange(N), side='right') - 1; pos = np.clip(pos, 0, len(be) - 1)  # last block end <= i
vS, vD, vL = ewvar(3600)[pos], ewvar(DAY)[pos], ewvar(7 * DAY)[pos]
lp_pool = lp; lp = np.log(q[be]); rS, rL = ewvar(3600)[pos], ewvar(7 * DAY)[pos]; lp = lp_pool   # same estimator on the reference
lq = np.log(q); mom = lq - np.interp(T - 6 * 3600, T, lq)                                         # 6h reference momentum
sigday = np.sqrt(vD * DAY)
pblk = p[be][np.clip(np.searchsorted(be, np.arange(N), side='right') - 1, 0, len(be) - 1)]  # last block-end price <= i

# ---------------------------------------------------------------- strategies
def unit(x, sa, sb):
    c = min(max(x, sa), sb); return (1 / c - (0 if sb == math.inf else 1 / sb)), (c - sa)
def openc(x, V, w):
    sa, sb = x * math.sqrt(1 - w), x * math.sqrt(1 + w); ux, uy = unit(x, sa, sb); return V / (ux * x * x + uy), sa, sb

GUARD = float(os.environ.get('GUARDBP', '0')) * 1e-4   # act only when |log(pool/ref)| < GUARD (Canary's MAX_DEV); 0 = off
STOPB = float(os.environ.get('STOPB', '0'))            # Leash stop-loss: exit to the twin's composition once the running
                                                       # hedged loss vs the twin since the day start passes STOPB; 0 = off

COSTS = []   # conversion costs (token1 raw) paid in the last decide() call
STOPS = []   # segments where the Leash stop fired in the last decide() call (each closes the sleeve's epoch)

def decide(kind, prm):
    """returns events [(seg, L, sa, sb, active, Xh, Yh)]; params apply after seg; event at -1 = initial"""
    x0 = sp[0]; ev = []; STOPS.clear(); COSTS.clear()
    if kind == 'full':
        ev.append((-1, V0 / (2 * x0), 0.0, math.inf, True, 0, 0)); return ev
    if kind in ('static', 'recentre', 'rorder'):
        L, sa, sb = openc(x0, V0, prm['w'])
    elif kind == 'vol':
        L, sa, sb = openc(x0, V0, min(max(prm['k'] * 0.03, 0.01), 0.3))
    elif kind in ('protect', 'cexprotect'):
        L, sa, sb = V0 / (2 * x0), 0.0, math.inf
    elif kind == 'trend':
        L, sa, sb = openc(x0, V0, prm['w'])
    sa0, sb0 = sa, sb
    ev.append((-1, L, sa, sb, True, 0, 0))
    if kind == 'static' and STOPB == 0: return ev
    act = True; Xh = Yh = 0.0; last = -1e18
    Ltw = V0 / (2 * x0); stopped = False; pending = False; curday = -1; base = None
    def hold(x):
        if act:
            ux, uy = unit(x, sa, sb); return L * ux, L * uy
        return Xh, Yh
    def convert(x, X, V, target, cf, qq):
        """move holdings X (value V at the pool price) into `target` params; conversion at the worse of pool and ref"""
        Lt, st, bt_ = target(V)
        ux, _ = unit(x, st, bt_); dX = Lt * ux - X
        cost = abs(dX) * x * x * cf + GAS + max(0.0, dX * (qq - x * x)); COSTS.append(cost)
        return target(V - cost)
    for j in np.where(SEND)[0]:
        x = s[j]; t = T[j]; qq = q[j]; pp = x * x
        cf = fee[j] + EXTRA
        guard_ok = GUARD == 0 or abs(math.log(pp / qq)) < GUARD
        if STOPB > 0:
            if day[j] != curday:
                curday = day[j]; pending = stopped
                X, Y = hold(x); Vs = X * qq + Y; Xt, Yt = Ltw / x, Ltw * x; Vt = Xt * qq + Yt
                base = (Vs, X * qq / Vs, qq, Vt, Xt * qq / Vt)
            if pending and guard_ok:
                # new day: reopen the strategy from the twin's composition
                X, Y = hold(x); V = X * pp + Y
                if kind == 'static':
                    tgt = lambda v: (v / (unit(x, sa0, sb0)[0] * pp + unit(x, sa0, sb0)[1]), sa0, sb0)
                elif kind in ('protect', 'cexprotect'):
                    tgt = None
                else:
                    w = prm.get('w', 0.05) if kind != 'vol' else min(max(prm['k'] * sigday[j], 0.01), 0.3)
                    tgt = lambda v, w=w: openc(x, v, w)
                if tgt is not None:
                    L, sa, sb = convert(x, X, V, tgt, cf, qq); act = True
                    ev.append((j, L, sa, sb, True, 0, 0))
                stopped = pending = False; last = t
                X, Y = hold(x); Vs = X * qq + Y; Xt, Yt = Ltw / x, Ltw * x; Vt = Xt * qq + Yt
                base = (Vs, X * qq / Vs, qq, Vt, Xt * qq / Vt)   # the stop budget restarts from the reopened position
                continue
            if not stopped and base is not None and guard_ok:   # never act on an off-market pool price, stops included
                X, Y = hold(x); Vs = X * qq + Y; es = Vs / base[0] - 1 - base[1] * (qq / base[2] - 1)
                Vt = Ltw / x * qq + Ltw * x; et = Vt / base[3] - 1 - base[4] * (qq / base[2] - 1)
                if es - et < -STOPB:
                    V = X * pp + Y
                    L, sa, sb = convert(x, X, V, lambda v: (v / (2 * x), 0.0, math.inf), cf, qq); act = True
                    ev.append((j, L, sa, sb, True, 0, 0)); stopped = True; last = t; STOPS.append(j)
                    continue
            if stopped: continue
        if not guard_ok or t - last < 3600 or kind == 'static': continue
        if kind == 'trend':
            if sa <= x <= sb: continue
            ux, uy = unit(x, sa, sb); X, Y = L * ux, L * uy; V = X * x * x + Y
            sk = 0.5 if mom[j] > 0 else -0.5      # lean the band towards the recent move: wider on the trend side
            w = prm['w']
            def skewed(v, x=x, w=w, sk=sk):
                a_, b_ = x * math.sqrt(max(1 - w * (1 - sk), 1e-6)), x * math.sqrt(1 + w * (1 + sk)); ux_, uy_ = unit(x, a_, b_)
                return v / (ux_ * x * x + uy_), a_, b_
            L, sa, sb = convert(x, X, V, skewed, cf, qq); ev.append((j, L, sa, sb, True, 0, 0)); last = t
            continue
        if kind in ('recentre', 'vol'):
            if sa <= x <= sb: continue
            ux, uy = unit(x, sa, sb); X, Y = L * ux, L * uy; V = X * x * x + Y
            w = prm['w'] if kind == 'recentre' else min(max(prm['k'] * sigday[j], 0.01), 0.3)
            L, sa, sb = convert(x, X, V, lambda v, w=w: openc(x, v, w), cf, qq); ev.append((j, L, sa, sb, True, 0, 0)); last = t
        elif kind == 'rorder':
            if sa <= x <= sb: continue
            ux, uy = unit(x, sa, sb); X, Y = L * ux, L * uy
            w = prm['w']
            if x > sb:   # all token1: a range just below the price buys token0 back as it falls, no swap
                sa, sb = x * math.sqrt(1 - w), x; L = max(Y - GAS, 1.0) / (x - sa)
            else:        # all token0: a range just above sells it as the price rises
                sa, sb = x, x * math.sqrt(1 + w); L = max(X - GAS / (x * x), 1e-30) / (1 / x - 1 / sb)
            ev.append((j, L, sa, sb, True, 0, 0)); last = t
        elif kind in ('protect', 'cexprotect'):
            hot = (vS[j] > prm['m'] * vL[j]) if kind == 'protect' else (rS[j] > prm['m'] * rL[j])
            if act and hot:
                Xh, Yh = L / x, L * x; act = False; ev.append((j, L, sa, sb, False, Xh, Yh)); last = t
            elif not act and ((vS[j] < vL[j]) if kind == 'protect' else (rS[j] < rL[j])):
                V = Xh * x * x + Yh
                L, sa, sb = convert(x, Xh, V, lambda v: (v / (2 * x), 0.0, math.inf), cf, qq); act = True
                ev.append((j, L, 0.0, math.inf, True, 0, 0)); last = t
    return ev

def path(ev):
    """vectorised holdings and fees from piecewise-constant params"""
    seg0 = np.array([e[0] for e in ev]) + 1          # first segment each regime applies to
    reg = np.searchsorted(seg0, np.arange(N), side='right') - 1
    Lr = np.array([e[1] for e in ev])[reg]; sar = np.array([e[2] for e in ev])[reg]; sbr = np.array([e[3] for e in ev])[reg]
    actr = np.array([e[4] for e in ev])[reg]; Xhr = np.array([e[5] for e in ev], float)[reg]; Yhr = np.array([e[6] for e in ev], float)[reg]
    inv_sb = np.where(np.isinf(sbr), 0.0, 1 / np.where(np.isinf(sbr), 1.0, sbr))
    c = np.clip(s, sar, sbr); X = np.where(actr, Lr * (1 / c - inv_sb), Xhr); Y = np.where(actr, Lr * (c - sar), Yhr)
    lo, hi = np.minimum(sp, s), np.maximum(sp, s); clo, chi = np.clip(lo, sar, sbr), np.clip(hi, sar, sbr)
    mv = hi > lo; inside = (sp >= sar) & (sp <= sbr)
    fr1 = np.where(mv, (chi - clo) / np.where(mv, hi - lo, 1), inside.astype(float))
    # (1/clo - 1/chi) / (1/lo - 1/hi) rewritten so it does not underflow when prices are close (stables)
    den = np.where(mv, hi - lo, 1.0)
    fr0 = np.where(mv, (chi - clo) / den * (lo * hi) / np.maximum(clo * chi, 1e-300), inside.astype(float))
    share = np.where(actr, Lr / (Lseg + Lr), 0.0)
    f0 = fin0 * fr0 * share; f1 = fin1 * fr1 * share
    # holdings after an event segment are the new regime's (the event happened at the end of that segment)
    for e in ev[1:]:
        j = e[0]
        if e[4]:
            uX, uY = unit(s[j], e[2], e[3]); X[j], Y[j] = e[1] * uX, e[1] * uY
        else:
            X[j], Y[j] = e[5], e[6]
    e0 = ev[0]; uX, uY = unit(sp[0], e0[2], e0[3]); X0, Y0 = e0[1] * uX, e0[1] * uY
    return X, Y, f0, f1, X0, Y0, len(ev) - 1

def marks(X, Y, f0, f1, X0, Y0, qq):
    I0 = X + np.cumsum(f0); I1 = Y + np.cumsum(f1)
    dI0 = np.diff(np.r_[X0, I0]); dI1 = np.diff(np.r_[Y0, I1])
    pnl = dI0 * qq + dI1                       # hedged: value change minus delta * reference change
    val = I0 * qq + I1
    return pnl, val, np.r_[X0 * qq[0] + Y0, val[:-1]]   # value before each segment

# ---------------------------------------------------------------- clocks
def passages(h):
    out = np.zeros(N, int); ref = math.log(p[0]); n = 0
    for i in np.where(BEND)[0]:
        x = math.log(p[i]); k = int(abs(x - ref) // h)
        if k: ref += math.copysign(k * h, x - ref); n += k
        out[i] = n
    return np.maximum.accumulate(out)
pc = passages(HB); K = max(1, pc[-1] // ND)
ep_tick = np.minimum(pc // K, ND - 1)
cf_ = np.cumsum(fin0 * q + fin1); ep_vol = np.minimum((cf_ / cf_[-1] * ND).astype(int), ND - 1)
CLOCKS = {'daily': day, 'tick': ep_tick, 'volume': ep_vol}

def epoch_ret(pnl, vbefore, ep):
    n = ep.max() + 1; first = np.r_[0, np.where(np.diff(ep) != 0)[0] + 1]
    vs = np.zeros(n); vs[ep[first]] = vbefore[first]; vs[vs == 0] = np.nan
    return np.bincount(ep, weights=pnl, minlength=n) / vs

# ---------------------------------------------------------------- run
if KIND == 'eth':
    STRATS = [('full', {}), ('static', {'w': 0.1}), ('static', {'w': 0.2}), ('static', {'w': 0.3}), ('static', {'w': 0.5}),
              ('recentre', {'w': 0.02}), ('recentre', {'w': 0.05}), ('recentre', {'w': 0.1}), ('recentre', {'w': 0.2}), ('recentre', {'w': 0.3}),
              ('vol', {'k': 2}), ('vol', {'k': 4}), ('rorder', {'w': 0.05}), ('rorder', {'w': 0.1}), ('rorder', {'w': 0.2}),
              ('protect', {'m': 1.5}), ('protect', {'m': 2.0}), ('cexprotect', {'m': 1.5}), ('cexprotect', {'m': 2.0}),
              ('trend', {'w': 0.05}), ('trend', {'w': 0.1})]
else:
    STRATS = [('full', {}), ('static', {'w': 0.0005}), ('static', {'w': 0.001}), ('static', {'w': 0.002}), ('static', {'w': 0.005}),
              ('recentre', {'w': 0.0005}), ('recentre', {'w': 0.001}), ('rorder', {'w': 0.001}), ('protect', {'m': 2.0})]
def name(k, prm): return k + ('' if not prm else ' ' + ','.join(f'{v:g}' for v in prm.values()))

def ruleB_on(I0, I1, X0, Y0, bounds):
    """Canary's endpoint score over consecutive boundaries (delta fixed at each boundary, oracle read at boundaries)"""
    v = I0[bounds] * q[bounds] + I1[bounds]; v0 = np.r_[X0 * q[0] + Y0, v[:-1]]; q0 = np.r_[q[0], q[bounds][:-1]]
    d0 = np.r_[X0 * q[0], (I0[bounds] * q[bounds])[:-1]] / v0
    return v / v0 - 1 - d0 * (q[bounds] / q0 - 1)
DEND = np.r_[np.where(np.diff(day) != 0)[0], N - 1]
RBH = float(os.environ.get('RBH', '0'))            # also score rule B with endpoints every RBH hours (summed per day)
if RBH:
    hb_ = ((T - T[0]) // (RBH * 3600)).astype(int); HEND = np.unique(np.r_[np.where(np.diff(hb_) != 0)[0], DEND])
SNAP = float(os.environ.get('SNAP', '0'))          # adversarial mark push at each day-end snapshot (fraction), 0 = off
TWAPS = float(os.environ.get('TWAPS', '0'))        # mark = mean reference over the last TWAPS seconds before each day end
if TWAPS:
    cq = np.r_[0.0, np.cumsum(q * np.diff(np.r_[T[0], T]))]; tq = np.r_[T[0], T]
    def twap_at(i):
        a_ = np.searchsorted(T, T[i] - TWAPS); w_ = T[i] - T[a_]
        return (cq[i + 1] - cq[a_ + 1]) / w_ if w_ > 0 else q[i]
    QTW = np.array([twap_at(i) for i in DEND])
def ruleB_marks(I0, I1, X0, Y0, qb):
    """rule B on day ends with given marks qb (one per day end)"""
    v = I0[DEND] * qb + I1[DEND]; v0 = np.r_[X0 * q[0] + Y0, v[:-1]]; q0 = np.r_[q[0], qb[:-1]]
    d0 = np.r_[X0 * q[0], (I0[DEND] * qb)[:-1]] / v0
    return v / v0 - 1 - d0 * (qb / q0 - 1)
def ruleB_adversarial(Is, It, m):
    """the curator pushes each day-end mark by +m, -m or 0, greedily maximising that day's excess (marks chain)"""
    qb = q[DEND].copy(); n = len(DEND)
    for k in range(n):
        best = None
        for sgn in (0.0, 1.0, -1.0):
            trial = qb.copy(); trial[k] = q[DEND[k]] * (1 + sgn * m)
            ex = (ruleB_marks(*Is, trial) - ruleB_marks(*It, trial))[k]
            if best is None or ex > best[0]: best = (ex, sgn)
        qb[k] = q[DEND[k]] * (1 + best[1] * m)
    return ruleB_marks(*Is, qb) - ruleB_marks(*It, qb)
# ---- on-chain-feasible judges: marks from a Chainlink-style oracle (updates on a DEV move or an HB-second heartbeat),
# checkpoint = the first swap after each oracle update, the hedge delta resets at every checkpoint
ORCMINV = float(os.environ.get('ORCMINV', '0')); ORCDELAY = float(os.environ.get('ORCDELAY', '0')); ORCFEE = float(os.environ.get('ORCFEE', '0')); FEEPPM = float(os.environ.get('FEEPPM', '3000')); ORCMAXD = float(os.environ.get('ORCMAXD', '3600')); DELAYS = []
ORCS = [(float(a), float(b)) for a, b in (x.split(':') for x in os.environ.get('ORCS', '').split(',') if x)]
def oracle_series(dev, hb):
    """A real feed: it updates on its own clock (first 5s sample where the reference moved DEV from the last round, or HB
    seconds passed), independent of swaps. A swap sees the last round before it; the first swap after a new round is a checkpoint."""
    m = (rt >= T[0] - 2 * hb) & (rt <= T[-1]); tt, cc = rt[m][::5], rc[m][::5] * 10.0 ** DEC
    ut = [tt[0]]; uv = [cc[0]]; last = cc[0]; lt = tt[0]
    for t_, c_ in zip(tt, cc):
        if abs(c_ / last - 1) >= dev or t_ - lt >= hb: last = c_; lt = t_; ut.append(t_); uv.append(c_)
    ut = np.array(ut); uv = np.array(uv)
    k = np.clip(np.searchsorted(ut, T, side='right') - 1, 0, len(ut) - 1)
    basis = q / (np.interp(T, rt, rc) * 10.0 ** DEC)          # the same slow USDT/USDC basis correction as the truth series
    qo = uv[k] * basis
    ub = np.unique(np.r_[np.where(np.diff(k) != 0)[0] + 1, N - 1])
    if ORCMINV > 0:
        # trigger rule: after a new round only a swap of at least ORCMINV dollars (whole swap) takes the checkpoint; a poker takes it
        # after ORCMAXD seconds if no such swap arrives. Marks are unchanged (a swap sees the last round); only the boundaries move.
        sid_ = np.cumsum(np.r_[0, SEND[:-1]]); segusd = (a0 * q + a1) / 10.0 ** DEC1 * USD1
        swusd = np.bincount(sid_, weights=segusd)[sid_]
        Q = np.where(swusd >= ORCMINV)[0]; starts = np.where(np.diff(k) != 0)[0] + 1
        j = np.searchsorted(Q, starts); jq = np.where(j < len(Q), Q[np.minimum(j, len(Q) - 1)], N - 1)
        jt = np.minimum(np.searchsorted(T, T[starts] + ORCMAXD), N - 1)
        trig = np.minimum(jq, jt)
        DELAYS.append((dev, hb, float(np.mean(T[trig] - T[starts])), float(np.median(T[trig] - T[starts])), float(np.mean(jq <= jt))))
        ub = np.unique(np.r_[trig, N - 1])
    if ORCDELAY > 0 and ORCMINV == 0 and ORCFEE == 0:
        # poke() model: a keeper takes the checkpoint ORCDELAY seconds after each new round, at the first swap record at or after that time. Marks unchanged.
        starts = np.where(np.diff(k) != 0)[0] + 1
        trig = np.minimum(np.searchsorted(T, T[starts] + ORCDELAY), N - 1)
        ub = np.unique(np.r_[trig, N - 1])
    if ORCFEE > 0:
        # fee-budget gate (self-financing checkpoints): after a new round a swap takes the checkpoint only if at least ORCFEE dollars of pool fees
        # accrued since the previous checkpoint (the fee tier is FEEPPM); a poker takes it after ORCMAXD seconds anyway. Marks unchanged.
        segusd_ = (a0 * q + a1) / 10.0 ** DEC1 * USD1; cumfee = np.cumsum(segusd_) * FEEPPM * 1e-6
        starts = np.where(np.diff(k) != 0)[0] + 1; cps = []; prev = 0.0; last_i = -1; used = []
        for s_ in starts:
            if s_ <= last_i: continue                                  # a round that arrived before the budget allowed the last one is merged
            i_ = int(np.searchsorted(cumfee, prev + ORCFEE)); i_ = max(i_, s_)
            jt_ = int(np.minimum(np.searchsorted(T, T[s_] + ORCMAXD), N - 1))
            i_ = min(i_, jt_, N - 1); cps.append(i_); used.append(s_); last_i = i_; prev = float(cumfee[i_])
        DELAYS.append((dev, hb, float(np.mean(T[cps] - T[used])) if cps else 0.0, float(np.median(T[cps] - T[used])) if cps else 0.0, 1.0))
        ub = np.unique(np.r_[np.array(cps, int), N - 1])
    LASTK.append(k)
    return qo, ub
LASTK = []
ORC = {(a, b): oracle_series(a, b) for a, b in ORCS} if REF == 'bin' else {}
for _d in DELAYS: print(f"checkpoint trigger (swap >= ${ORCMINV:g} / fee budget ${ORCFEE:g}), poker after {ORCMAXD:g}s: mean delay {_d[2]:.0f}s, median {_d[3]:.0f}s, {_d[4]*100:.0f}% taken by a swap (rest by the poker)")
if os.environ.get('DIAG') and LASTK:
    # why is the inline checkpoint a worse mark than a poke() a minute later? deviation of the pool from the reference at each candidate checkpoint
    k = LASTK[0]; st = np.where(np.diff(k) != 0)[0] + 1; g = np.abs(np.log(p / q)); rng_ = np.random.default_rng(3)
    first_in_blk = np.r_[True, blk[1:] != blk[:-1]]
    print(f"DIAG pool-ref deviation |log(pool/ref)| in bp: all swap ends median {np.median(g)*1e4:.1f} mean {g.mean()*1e4:.1f}")
    for lab, ix in (('inline (first swap after a new round)', st), ('poke 60s after the round', np.minimum(np.searchsorted(T, T[st] + 60), N - 1)),
                    ('poke 300s after the round', np.minimum(np.searchsorted(T, T[st] + 300), N - 1)), ('random swaps', rng_.integers(0, N, len(st)))):
        print(f"DIAG {lab:40s} median {np.median(g[ix])*1e4:6.1f} mean {g[ix].mean()*1e4:6.1f} bp; 90th pct {np.percentile(g[ix], 90)*1e4:6.1f}; share above 20bp {np.mean(g[ix] > 0.002)*100:4.1f}%")
    sz = (a0 * q + a1) / 10.0 ** DEC1 * USD1
    print(f"DIAG swap size at inline checkpoints: median ${np.median(sz[st]):,.0f} vs all swaps median ${np.median(sz):,.0f}")
def ruleB_gen(I0, I1, X0, Y0, bounds, qq):
    v = I0[bounds] * qq[bounds] + I1[bounds]; v0 = np.r_[X0 * qq[0] + Y0, v[:-1]]; q0 = np.r_[qq[0], qq[bounds][:-1]]
    d0 = np.r_[X0 * qq[0], (I0[bounds] * qq[bounds])[:-1]] / v0
    return v / v0 - 1 - d0 * (qq[bounds] / q0 - 1)
def rawgen(I0, I1, X0, Y0, bounds, qq):
    v = I0[bounds] * qq[bounds] + I1[bounds]; v0 = np.r_[X0 * qq[0] + Y0, v[:-1]]
    return v / v0 - 1
if KIND == 'eth':                                          # declared ordinary-LP baseline: a static +-50% range opened at the start (never touched)
    _L, _sa, _sb = openc(sp[0], V0, 0.5); _bx, _by, _bf0, _bf1, _bX0, _bY0, _ = path([(-1, _L, _sa, _sb, True, 0, 0)])
    BASE50 = (_bx + np.cumsum(_bf0), _by + np.cumsum(_bf1), _bX0, _bY0)
else: BASE50 = None
USDK = USD1 / 10.0 ** DEC1
TW = None
res = {}
for kind, prm in STRATS:
    _ev = decide(kind, prm); _costs = float(sum(COSTS)); _stops = list(STOPS)
    X, Y, f0, f1, X0, Y0, nev = path(_ev)
    OX, OY, of0, of1, OX0, OY0, _ = path(_ev[:1])             # frozen own-entry control: the opening range, never touched again
    STOPS[:] = _stops
    pt, vt, vbt = marks(X, Y, f0, f1, X0, Y0, q)          # truth
    pp, vp, vbp = marks(X, Y, f0, f1, X0, Y0, pblk)       # pool-native: last block-end pool price
    de = np.r_[np.where(np.diff(day) != 0)[0], N - 1]     # last segment of each day
    # rule B: daily endpoint, delta fixed at the previous day end, oracle only at day ends
    I0 = X + np.cumsum(f0); I1 = Y + np.cumsum(f1)
    vB = I0[de] * q[de] + I1[de]; vB0 = np.r_[X0 * q[0] + Y0, vB[:-1]]; qB0 = np.r_[q[0], q[de][:-1]]
    dB0 = np.r_[X0 * q[0], (I0[de] * q[de])[:-1]] / vB0
    rB = vB / vB0 - 1 - dB0 * (q[de] / qB0 - 1)
    _f = np.zeros(ND); _f[day[de]] = rB; rB = _f              # one entry per calendar day (a day with no swaps scores 0)
    stops = list(STOPS)
    if kind == 'full': TW = (I0, I1, X0, Y0)
    OW = (OX + np.cumsum(of0), OY + np.cumsum(of1), OX0, OY0)
    bounds = np.unique(np.r_[DEND, np.array(stops, int)]) if stops else DEND
    sub = ruleB_on(I0, I1, X0, Y0, bounds) - ruleB_on(TW[0], TW[1], TW[2], TW[3], bounds)   # excess per (sub-)epoch
    extra = {}
    if SNAP and kind != 'full':
        extra['adv'] = ruleB_adversarial((I0, I1, X0, Y0), TW, SNAP)
    vday = (X + np.cumsum(f0))[DEND] * q[DEND] + (Y + np.cumsum(f1))[DEND]          # unhedged value at day ends
    _r = vday / np.r_[X0 * q[0] + Y0, vday[:-1]] - 1
    extra['raw'] = np.zeros(ND); extra['raw'][day[DEND]] = _r
    if RBH and kind != 'full':
        hx = ruleB_on(I0, I1, X0, Y0, HEND) - ruleB_on(*TW, HEND)
        extra['rbh'] = np.bincount(day[HEND], weights=hx, minlength=ND)
    for (a_, b_), (qo, ub) in ORC.items():
        if kind != 'full':
            ex = ruleB_gen(I0, I1, X0, Y0, ub, qo) - ruleB_gen(*TW, ub, qo)
            extra[f'orc_{a_}_{b_}'] = np.bincount(day[ub], weights=ex, minlength=ND)
            hf = ruleB_gen(*TW, ub, qo); ho = ruleB_gen(*OW, ub, qo); hc = ruleB_gen(I0, I1, X0, Y0, ub, qo)
            extra[f'orcF_{a_}_{b_}'] = np.bincount(day[ub], weights=hc - np.maximum(hf, ho), minlength=ND)       # full rule: candidate minus max(incumbent = full-range, full-range, frozen own entry)
            extra[f'orcO_{a_}_{b_}'] = np.bincount(day[ub], weights=hc - ho, minlength=ND)                       # management effect only: candidate minus its own frozen entry
            rc = rawgen(I0, I1, X0, Y0, ub, qo)
            extra[f'orcRF_{a_}_{b_}'] = np.bincount(day[ub], weights=rc - rawgen(*TW, ub, qo), minlength=ND)       # raw net excess over the full-range baseline
            if BASE50 is not None: extra[f'orcRS_{a_}_{b_}'] = np.bincount(day[ub], weights=rc - rawgen(*BASE50, ub, qo), minlength=ND)   # over a static +-50% baseline
    if TWAPS and kind != 'full':
        extra['twap'] = ruleB_marks(I0, I1, X0, Y0, QTW) - ruleB_marks(*TW, QTW)
    def _dec(Xp, Yp, f0p, f1p, X0p, Y0p, cost):
        end = (Xp + np.cumsum(f0p))[-1] * q[-1] + (Yp + np.cumsum(f1p))[-1]; fe = float((f0p * q[-1]).sum() + f1p.sum()); st = X0p * q[0] + Y0p
        tot = (end - st) / V0 / YRS * 100; fe_ = fe / V0 / YRS * 100; co = cost / V0 / YRS * 100
        return dict(total=float(tot), fees=float(fe_), cost=float(co), pos=float(tot - fe_ + co))   # APR % of the opening $1M; fees marked at the end price
    extra['dec'] = _dec(X, Y, f0, f1, X0, Y0, _costs); extra['dec_own'] = _dec(OX, OY, of0, of1, OX0, OY0, 0.0)
    res[name(kind, prm)] = dict(**extra, moves=nev, stops=len(stops), truth={c: epoch_ret(pt, vbt, ep) for c, ep in CLOCKS.items()},
                                pool=epoch_ret(pp, vbp, day), ruleB=rB, sub=sub, subday=day[bounds])
tw = res['full']
print(f"full-range twin itself: truth {np.nansum(tw['truth']['daily'])/YRS*100:.2f}% APR hedged, pool-native {np.nansum(tw['pool'])/YRS*100:.2f}%, rule B {np.nansum(tw['ruleB'])/YRS*100:.2f}%")
print(f"\nexcess over the full-range twin, APR (truth = marked to {'Binance 1s' if REF=='bin' else 'fair price 1'}; pool = pool-native; ruleB = daily endpoint; two = two-speed)")
print(f"{'strategy':16s} {'moves':>5s} {'truth':>8s} {'pool':>8s} {'ruleB':>8s} {'two':>8s} | corr with truth per day: {'pool':>5s} {'ruleB':>6s} {'two':>5s} | {'stale gap':>9s}")
J = {}
for nm, r in res.items():
    if nm == 'full': continue
    tr = r['truth']['daily'] - tw['truth']['daily']; po = r['pool'] - tw['pool']; rb = r['ruleB'] - tw['ruleB']
    corr = (rb - po); two = po.copy()
    for k in range(1, len(po)): two[k] = po[k] + np.nanmean(corr[:k])
    J[nm] = dict(truth=tr, pool=po, ruleB=rb, two=two)
    apr = lambda x: np.nansum(x) / YRS * 100
    cc = lambda a: np.corrcoef(np.nan_to_num(a), np.nan_to_num(tr))[0, 1]
    print(f"{nm:16s} {r['moves']:5d} {apr(tr):8.2f} {apr(po):8.2f} {apr(rb):8.2f} {apr(two):8.2f} | {'':25s}{cc(po):5.2f} {cc(rb):6.2f} {cc(two):5.2f} | {apr(po)-apr(tr):9.2f}")
def spearman(a, b):
    ra = np.argsort(np.argsort(a)); rb_ = np.argsort(np.argsort(b)); return np.corrcoef(ra, rb_)[0, 1]
tot = {k: np.array([np.nansum(J[nm][k]) for nm in J]) for k in ('truth', 'pool', 'ruleB', 'two')}
print("rank agreement with truth across strategies (Spearman): " + ", ".join(f"{k} {spearman(tot[k], tot['truth']):.2f}" for k in ('pool', 'ruleB', 'two')))
winners = [nm for nm in J if np.nansum(J[nm]['truth']) > 0]
print("strategies that beat the twin on truth:", winners if winners else "none")
print("worst rule-B excess per epoch (stops close the epoch):", ", ".join(f"{nm} {np.nanmin(res[nm]['sub'])*100:.2f}% ({res[nm]['stops']} stops)" for nm in J))


# ---------------------------------------------------------------- trust speed: betting on truth excess per clock
KMAX = float(os.environ.get('KMAX', '0'))               # >0: valid rule, no clip, bet sizes <= KMAX (= 1 / worst epoch loss)
KAPPA = [k for k in [1, 3, 10, 30, 100, 300, 1000, 3000, 10000] if KMAX == 0 or k <= KMAX] or [KMAX]
M = 20.0
def betting(e):
    e = np.nan_to_num(e); Ws = np.ones((len(KAPPA), len(e)))
    for a, kp in enumerate(KAPPA):
        w = 1.0
        for k, x in enumerate(e):
            f = kp * x if KMAX else max(-0.5, min(0.5, kp * x))
            w = w * max(0.0, 1 + f); Ws[a, k] = w        # cap applies to the combined weight, not per bet size
    return np.minimum(M, Ws.mean(0))
def days_to(Wp, ep_end_day):
    hit = np.where(Wp >= M * 0.999)[0]; return int(ep_end_day[hit[0]]) + 1 if len(hit) else None
print(f"\ntrust speed: mixture-of-bet-sizes wealth on truth excess (cap {M:g}); days to reach the cap, final wealth")
print(f"{'strategy':16s} " + " ".join(f"{c:>16s}" for c in list(CLOCKS) + ['clock mixture']))
speed = {}
for nm in J:
    row = []; daily_paths = []
    for c, ep in CLOCKS.items():
        e = res[nm]['truth'][c] - tw['truth'][c]; Wp = betting(e)
        last = np.r_[np.where(np.diff(ep) != 0)[0], N - 1]; endday = day[last]
        dt = days_to(Wp, endday); row.append(f"{(str(dt)+'d') if dt else '-':>6s} W={Wp[-1]:7.2f}")
        dp = np.ones(ND); k = 0
        for dd in range(ND):
            while k < len(endday) and endday[k] <= dd: k += 1
            k = min(k, len(Wp)); dp[dd] = Wp[k - 1] if k else 1.0
        daily_paths.append(dp)
    mix = np.mean(daily_paths, 0); dtm = days_to(mix, np.arange(ND))
    row.append(f"{(str(dtm)+'d') if dtm else '-':>6s} W={mix[-1]:7.2f}")
    speed[nm] = dict(daily=row[0], mix=row[-1])
    print(f"{nm:16s} " + " ".join(f"{x:>16s}" for x in row))
if outpath:
    json.dump({nm: {k: np.nan_to_num(v).tolist() for k, v in J[nm].items()} for nm in J}, open(outpath, 'w'))
if KMAX:
    print(f"\nvalid betting (no clip, bet sizes <= {KMAX:g}, cap on the combined weight) on rule-B excess per epoch")
    print(f"{'strategy':16s} {'W>=2':>6s} {'W>=20':>6s} {'final W':>9s}  {'epochs':>6s}")
    for nm in J:
        e = np.nan_to_num(res[nm]['sub']); Wp = betting(e); sd = res[nm]['subday']
        f2 = np.where(Wp >= 2)[0]; f20 = np.where(Wp >= M * 0.999)[0]
        print(f"{nm:16s} {(str(sd[f2[0]]+1)+'d') if len(f2) else '-':>6s} {(str(sd[f20[0]]+1)+'d') if len(f20) else '-':>6s} {Wp[-1]:9.3g}  {len(e):6d}")
if SNAP:
    print(f"\nsnapshot manipulation: curator pushes each day-end mark by up to {SNAP*100:g}% in its favour (marks chain into the next day)")
    print(f"{'strategy':16s} {'honest APR':>10s} {'pushed APR':>10s} | valid betting final W: {'honest':>7s} {'pushed':>7s}  days to 20x pushed")
    for nm in J:
        h = np.nan_to_num(res[nm]['ruleB'] - tw['ruleB']); a_ = np.nan_to_num(res[nm]['adv'])
        Wh, Wa = betting(h), betting(a_); f20 = np.where(Wa >= M * 0.999)[0]
        print(f"{nm:16s} {h.sum()/YRS*100:10.2f} {a_.sum()/YRS*100:10.2f} | {'':23s}{Wh[-1]:7.3g} {Wa[-1]:7.3g}  {(str(f20[0]+1)+'d') if len(f20) else '-'}")
if TWAPS:
    tt = np.array([np.nansum(J[nm]['truth']) for nm in J]); tw_ = np.array([np.nansum(res[nm]['twap']) for nm in J])
    print(f"\nrule B with a {TWAPS:g}s time-averaged mark: rank agreement with truth {spearman(tw_, tt):.2f} (point mark {spearman(tot['ruleB'], tt):.2f})")
if RBH:
    tt = np.array([np.nansum(J[nm]['truth']) for nm in J]); hh = np.array([np.nansum(res[nm]['rbh']) for nm in J])
    print(f"\nrule B with {RBH:g}h endpoints: rank agreement with truth {spearman(hh, tt):.2f} (daily {spearman(tot['ruleB'], tt):.2f})")
    print(f"{'strategy':16s} {'truth APR':>9s} {'t-stat':>7s} {'ruleB 1d':>9s} {'ruleB '+format(RBH,'g')+'h':>9s} {'raw (unhedged)':>15s}")
    for nm in J:
        tr = np.nan_to_num(J[nm]['truth']); hx = np.nan_to_num(res[nm]['rbh'])
        tsd = tr.mean() / tr.std(ddof=1) * np.sqrt(len(tr)) if tr.std() > 0 else 0
        rw = np.nan_to_num(res[nm]['raw'] - res['full']['raw'])
        print(f"{nm:16s} {tr.sum()/YRS*100:9.2f} {tsd:7.2f} {np.nansum(J[nm]['ruleB'])/YRS*100:9.2f} {hx.sum()/YRS*100:9.2f} {rw.sum()/YRS*100:15.2f}")
SUMMARY = os.environ.get('SUMMARY')
if SUMMARY:
    out = {'pool': os.path.basename(sys.argv[1]), 'twin_truth': float(np.nansum(tw['truth']['daily']) / YRS * 100), 'twin_dec': tw['dec'], 'swaps_per_day': float(SEND.sum() / ND), 'fees_usd_per_day': float((fin0 * q + fin1).sum() * USDK / ND), 'strategies': {}}
    for nm in J:
        tr = np.nan_to_num(J[nm]['truth']); rb = np.nan_to_num(J[nm]['ruleB'])
        raw = np.nan_to_num(res[nm]['raw'] - res['full']['raw'])
        sub = np.nan_to_num(res[nm]['sub']); Wv = betting(sub)
        out['strategies'][nm] = dict(
            truth=float(tr.sum() / YRS * 100), t_truth=float(tr.mean() / tr.std(ddof=1) * np.sqrt(len(tr))) if tr.std() > 0 else 0.0,
            ruleB=float(rb.sum() / YRS * 100), ruleB_h=float(np.nansum(res[nm]['rbh']) / YRS * 100) if 'rbh' in res[nm] else None,
            raw=float(raw.sum() / YRS * 100), t_raw=float(raw.mean() / raw.std(ddof=1) * np.sqrt(len(raw))) if raw.std() > 0 else 0.0,
            W_final=float(Wv[-1]), W_max=float(Wv.max()), stops=int(res[nm]['stops']), worst_epoch=float(sub.min() * 100),
            sub=sub.tolist(), rawd=raw.tolist(), trd=tr.tolist())
        out['strategies'][nm]['dec'] = res[nm]['dec']; out['strategies'][nm]['dec_own'] = res[nm]['dec_own']
        for (a_, b_) in ORC:
            for pre in ('orc', 'orcF', 'orcO', 'orcRF', 'orcRS'):
                kk = f'{pre}_{a_}_{b_}'
                if kk not in res[nm]: continue
                o = np.nan_to_num(res[nm][kk])
                out['strategies'][nm][kk] = dict(apr=float(o.sum() / YRS * 100), t=float(o.mean() / o.std(ddof=1) * np.sqrt(len(o))) if o.std() > 0 else 0.0, d=o.tolist())
        out['checkpoints_per_day'] = {f'{a_}_{b_}': float(len(ORC[(a_, b_)][1]) / ND) for (a_, b_) in ORC}
    json.dump(out, open(SUMMARY, 'w'), indent=1)
if ORC:
    print("\non-chain-feasible judges: marks from a Chainlink-style oracle, hedge resets at the first swap after each update")
    for (a_, b_), (qo, ub) in ORC.items():
        k_ = f'orc_{a_}_{b_}'
        tt = np.array([np.nansum(J[nm]['truth']) for nm in J]); oo = np.array([np.nansum(res[nm][k_]) for nm in J])
        print(f"  oracle: {a_*100:g}% deviation / {b_/3600:g}h heartbeat -> {len(ub)/ND:.1f} checkpoints/day; rank agreement with truth {spearman(oo, tt):.2f} (daily rule B {spearman(tot['ruleB'], tt):.2f})")
    k0 = f"orc_{ORCS[0][0]}_{ORCS[0][1]}"
    print(f"\n{'strategy':16s} {'truth':>8s} {'t':>6s} | {'oracle judge':>12s} {'t':>6s} | {'rule B 1d':>9s}")
    for nm in J:
        tr = np.nan_to_num(J[nm]['truth']); o = np.nan_to_num(res[nm][k0])
        ts = lambda x: x.mean() / x.std(ddof=1) * np.sqrt(len(x)) if x.std() > 0 else 0
        print(f"{nm:16s} {tr.sum()/YRS*100:8.2f} {ts(tr):6.1f} | {o.sum()/YRS*100:12.2f} {ts(o):6.1f} | {np.nansum(J[nm]['ruleB'])/YRS*100:9.2f}")
