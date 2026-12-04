"""Toxic-flow accounting and a dynamic-fee counterfactual on a real swap record (research).
usage: [DEC=-12 INV=0 REF2=...] python3 -I flow.py swaps_exact.json ref.npz
Per swap (all segments of one tx): LP P&L at the reference mark, fees, and the observable pre-swap deviation m = log(pool/ref).
A swap is 'correcting' if it trades against the deviation (pool above ref and token0 in, or below and token1 in).
Dynamic-fee model (first order): arb of size X = K*delta moves the pool from m to the no-arb band edge f; with fee f' = max(f0, a*|m|)
it moves delta' = |m| - f', pays fee f'*X', and the LP's markout loss is K*(m^2 - f'^2)/2 (K from the observed swap and f0).
Retail swaps (non-correcting) are untouched. Result per $ of in-range liquidity (2*L*sqrt(p), token1)."""
import sys, os, json
import numpy as np
path, refpath = sys.argv[1], sys.argv[2]
DEC = int(os.environ.get('DEC', '-12')); INV = os.environ.get('INV', '0') == '1'; REF2 = os.environ.get('REF2')
d = json.load(open(path)); R = d['rows']
blk = np.array([r[0] for r in R], float); idx = np.array([r[1] for r in R], float)
bt = np.array(json.load(open(os.environ['BLOCKTS'])), float); T = np.interp(blk, bt[:, 0], bt[:, 1])
s = np.array([r[4] for r in R], float) / 2.0 ** 96
a0 = np.array([r[2] for r in R], float); a1 = np.array([r[3] for r in R], float)
L = np.array([r[5] for r in R], float); fee = np.array([r[7] for r in R], float) / 1e6
z = np.load(refpath); rt, rc = z['t'].astype(float), z['c']
if REF2: z2 = np.load(REF2); rc = rc / np.interp(rt, z2['t'].astype(float), z2['c'])
if INV: rc = 1 / rc
keep = (T >= rt[0]) & (T <= rt[-1]); sl = np.where(keep)[0]
blk, idx, T, s, a0, a1, L, fee = blk[sl], idx[sl], T[sl], s[sl], a0[sl], a1[sl], L[sl], fee[sl]
sp = np.concatenate([[s[0]], s[:-1]]); p = s * s
q = np.interp(T, rt, rc) * 10.0 ** DEC
g = np.log(p / q); hb = ((T - T[0]) // 3600).astype(int)
med = np.array([np.median(g[hb == h]) if (hb == h).any() else np.nan for h in range(hb.max() + 1)])
ok = ~np.isnan(med); q = q * np.exp(np.interp(T, np.arange(len(med))[ok] * 3600 + 1800 + T[0], med[ok]))
# observable reference for the fee rule: a Chainlink-style feed (new round when |move| > DEV or after HB seconds, sampled every 5 s)
DEV = float(os.environ.get('ORCDEV', '0')); HB = float(os.environ.get('ORCHB', '3600'))
qf = q
if DEV > 0:
    gt = np.arange(T[0] - 3600, T[-1] + 1, 5.0); gq = np.interp(gt, T, q)    # truth on a 5 s grid (q already basis-adjusted)
    last = gq[0]; lt = gt[0]; fv = np.empty(len(gt))
    for i in range(len(gt)):
        if abs(gq[i] / last - 1) > DEV or gt[i] - lt >= HB: last = gq[i]; lt = gt[i]
        fv[i] = last
    qf = np.interp(T, gt, fv)
YRS = (T[-1] - T[0]) / 86400 / 365
# segment-level token1 P&L of the LP at the reference mark, before fees
out1 = np.where(a0 > 0, a0 * s * sp, 0.0); out0 = np.where(a1 > 0, a1 / (s * sp), 0.0)   # constant L inside a segment: out/in = s*sp (or its inverse)
inval = np.where(a0 > 0, a0 * q, a1)
pnl = np.where(a0 > 0, a0 * q - out1, a1 - out0 * q)            # LP gain at mark (negative = loss)
fin = np.where(a0 > 0, a0 * fee / (1 - fee) * q, a1 * fee / (1 - fee))
# group into swaps
sid = np.cumsum(np.r_[0, (blk[1:] != blk[:-1]) | (idx[1:] != idx[:-1])]); n = sid.max() + 1
def agg(x): return np.bincount(sid, weights=x, minlength=n)
first = np.r_[0, np.where(np.diff(sid) > 0)[0] + 1]
P, F, V = agg(pnl), agg(fin), agg(inval)
mpre = np.log(sp[first] ** 2 / qf[first]);   # deviation the hook could see (feed), not the true one
mtrue = np.log(sp[first] ** 2 / q[first]); tok0 = a0[first] > 0
f0 = fee[first]; Tn = T[first]
corr = ((mpre > 0) & tok0) | ((mpre < 0) & ~tok0)
tvl = 2 * L * s * 1.0                                           # token1 value of in-range liquidity, per segment
dur = np.r_[np.diff(T), 0]; tvl_avg = (tvl * dur).sum() / dur.sum()
def apr(x): return x / YRS / tvl_avg * 100
print(f"{os.path.basename(path)}: {n} swaps, {YRS*365:.0f} days, fee {f0.mean()*1e4:.1f}bp, avg in-range liquidity ${tvl_avg/10**6/ (1 if True else 1):.3g} (token1 raw/1e6; use ratios)")
print(f"  volume {apr(V.sum())/1:8.0f}% of in-range liquidity per year")
print(f"  fees earned     {apr(F.sum()):7.2f}% APR   LP markout (adverse selection) {apr(P.sum()):7.2f}%   net {apr(F.sum()+P.sum()):7.2f}%")
print(f"  correcting swaps: {corr.mean()*100:.0f}% of swaps, {V[corr].sum()/V.sum()*100:.0f}% of volume; their markout {apr(P[corr].sum()):7.2f}%  fees {apr(F[corr].sum()):6.2f}%")
print(f"  other swaps     : markout {apr(P[~corr].sum()):7.2f}%  fees {apr(F[~corr].sum()):6.2f}%")
mm = np.abs(mpre)
for thr in (0.0005, 0.001, 0.002):
    big = corr & (mm > thr)
    print(f"  correcting with |m| > {thr*1e4:.0f}bp: {big.mean()*100:4.1f}% of swaps, {V[big].sum()/V.sum()*100:4.1f}% of volume, markout {apr(P[big].sum()):7.2f}%")
# dynamic fee model. True arb swaps (against the TRUE deviation): size X = K*(|m|-f0); a fee f' makes them trade X' = K*(|m|-f') and
# pay f'*X'; markout loss K*(m^2-f'^2)/2. The hook sets f' from the FEED deviation only (and only for swaps that correct it).
# Swaps that are not true arbs (retail) are assumed to leave if surcharged (conservative: LP gets nothing from them);
# we also report how much retail volume the rule would have surcharged.
mt = np.abs(mtrue); corr_true = ((mtrue > 0) & tok0) | ((mtrue < 0) & ~tok0)
corr_feed = ((mpre > 0) & tok0) | ((mpre < 0) & ~tok0)
print(f"  feed: deviation {DEV*100:g}%, heartbeat {HB/3600:g}h; true-arb swaps {corr_true.mean()*100:.0f}%; feed says 'correcting' on {corr_feed.mean()*100:.0f}% of swaps")
for al in (0.3, 0.5, 0.7):
    fd = np.where(corr_feed, np.maximum(f0, al * np.abs(mpre)), f0)
    arb = corr_true & (mt > f0)
    K = np.zeros(n); K[arb] = V[arb] / np.maximum(mt[arb] - f0[arb], 1e-9)
    fee_new = F.copy(); pnl_new = P.copy()
    Xn = K * np.maximum(mt - fd, 0)
    fee_new[arb] = Xn[arb] * fd[arb]
    pnl_new[arb] = -K[arb] * np.maximum(mt[arb] ** 2 - np.maximum(fd[arb], 0) ** 2, 0) / 2
    retail = ~arb & (fd > f0)                                     # surcharged but not arbitrage: assumed lost (fee 0, markout 0)
    fee_new[retail] = 0.0; pnl_new[retail] = 0.0
    lost_retail_fee = F[retail].sum(); lost_retail_pnl = P[retail].sum()
    print(f"  fee rule max(base, {al}*|feed m|): net {apr(fee_new.sum()+pnl_new.sum()):6.2f}%  (base {apr(F.sum()+P.sum()):.2f}%, gain {apr(fee_new.sum()+pnl_new.sum()-F.sum()-P.sum()):+.2f} pts) | retail swaps surcharged {retail.mean()*100:.1f}% of swaps, {V[retail].sum()/V.sum()*100:.1f}% of volume (counted as lost; their fees {apr(lost_retail_fee):.2f}% APR, their markout {apr(lost_retail_pnl):.2f}%)")
    if os.environ.get('DUMP') and al == float(os.environ.get('DUMPAL', '0.5')):
        # per-swap effective fee factor: (new fee income + new markout - old markout) / old fee income, applied to every segment of the swap
        phi = np.where(F > 0, (fee_new + pnl_new - P) / np.where(F > 0, F, 1), 1.0)
        np.save(os.environ['DUMP'], phi[sid])
        print(f"  dumped per-segment fee factors (mean {phi[sid].mean():.2f}) to {os.environ['DUMP']}")
