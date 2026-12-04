"""Power of a swap-level A/B between fee policies (research). Candidate policy max(base, a*|feed m|) governs a random share rho of swaps
(chosen by an unbiased coin per swap, as block-hash parity would). Score = LP net per unit volume (fees + markout at the reference, bp of volume).
Reports the true effect, its standard error and the t-stat after D days, from the real per-swap markouts.
usage: ORCDEV=0.005 DEC=-12 python3 -I ab.py swaps.json ref.npz"""
import sys, os
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'flow.py')).read()
exec(compile(src[:src.index("# dynamic fee model.")], 'flow_head', 'exec'))
mt = np.abs(mtrue); corr_true = ((mtrue > 0) & tok0) | ((mtrue < 0) & ~tok0); corr_feed = ((mpre > 0) & tok0) | ((mpre < 0) & ~tok0)
al = float(os.environ.get('ALPHA', '0.5'))
fd = np.where(corr_feed, np.maximum(f0, al * np.abs(mpre)), f0)
arb = corr_true & (mt > f0); K = np.zeros(n); K[arb] = V[arb] / np.maximum(mt[arb] - f0[arb], 1e-9)
fee_new = F.copy(); pnl_new = P.copy()
fee_new[arb] = (K * np.maximum(mt - fd, 0))[arb] * fd[arb]; pnl_new[arb] = -K[arb] * np.maximum(mt[arb] ** 2 - fd[arb] ** 2, 0) / 2
ret = ~arb & (fd > f0); fee_new[ret] = 0; pnl_new[ret] = 0
bpb = 1e4 * (F + P) / V; bpc = 1e4 * (fee_new + pnl_new) / np.maximum(V, 1)   # net bp of the swap's volume, base vs candidate policy
# effect of the candidate policy on a swap, as in this model (note: arb swaps shrink under the candidate, so use totals, not per-swap bp)
Tn = T[first]; day = ((Tn - Tn[0]) // 86400).astype(int); ND = day.max() + 1
true_eff = (fee_new + pnl_new - F - P).sum() / V.sum() * 1e4                # bp of base volume
print(f"{os.path.basename(path)}: policy effect {true_eff:+.3f} bp of volume = {apr((fee_new+pnl_new-F-P).sum()):+.2f} pts APR of in-range liquidity; per-swap net sd {np.std(bpb):.1f} bp (mean {np.mean(bpb):+.2f})")
rng = np.random.default_rng(1)
for rho in (0.01, 0.05, 0.2):
    for D in (30, 90, 181):
        ts = []
        for rep in range(200):
            sel = (day < D); coin = rng.random(n) < rho
            c = sel & coin; i = sel & ~coin
            # candidate arm uses the new net, incumbent arm the base net, both as net per unit of BASE volume (the swaps' own volume)
            gc = (fee_new + pnl_new)[c].sum() / V[c].sum(); gi = (F + P)[i].sum() / V[i].sum()
            # bootstrap-free SE: per-swap delta-method on ratio estimators
            xc = (fee_new + pnl_new)[c] - gc * V[c]; xi = (F + P)[i] - gi * V[i]
            se = np.sqrt(xc.var() * len(xc) / V[c].sum() ** 2 + xi.var() * len(xi) / V[i].sum() ** 2)
            ts.append(((gc - gi) * 1e4, se * 1e4))
        d = np.array(ts); print(f"  share {rho*100:4.0f}%  {D:3d} days: measured effect {d[:,0].mean():+6.3f} bp (true {true_eff:+.3f}), SE {d[:,1].mean():.3f} bp, t = {np.mean(d[:,0]/d[:,1]):5.2f}, P(t>2) {np.mean(d[:,0]/d[:,1]>2):.2f}")
