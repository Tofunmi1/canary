"""Fee-rule parameter sweep (research): fee = clip(max(base, a*|feed m|), base, cap) on swaps that correct the feed deviation.
usage: DEC=-12 python3 -I feesweep.py swaps.json ref.npz   (loops over feed resolution inside)"""
import sys, os
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'flow.py')).read()
head = src[:src.index("# dynamic fee model.")]
base_dev = os.environ.get('ORCDEV')
rows = []
for dev in (0.0025, 0.005):
    os.environ['ORCDEV'] = str(dev)
    g = {'__file__': os.path.abspath('flow.py')}
    import io, contextlib
    with contextlib.redirect_stdout(io.StringIO()):
        exec(compile(head, 'flow_head', 'exec'), g)
    n, V, F, P, f0, mpre, mtrue, tok0, apr = (g[k] for k in ('n', 'V', 'F', 'P', 'f0', 'mpre', 'mtrue', 'tok0', 'apr'))
    np_ = g['np']
    mt = np_.abs(mtrue); corr_true = ((mtrue > 0) & tok0) | ((mtrue < 0) & ~tok0); corr_feed = ((mpre > 0) & tok0) | ((mpre < 0) & ~tok0)
    arb = corr_true & (mt > f0); K = np_.zeros(n); K[arb] = V[arb] / np_.maximum(mt[arb] - f0[arb], 1e-9)
    base = apr(F.sum() + P.sum())
    print(f"feed {dev*100:g}%/1h: base net {base:.2f}% of in-range liquidity APR")
    print(f"   {'alpha':>5s} {'cap bp':>6s} | {'net':>6s} {'gain':>6s} | retail surcharged (vol)  arb volume kept")
    for al in (0.3, 0.5, 0.7):
        for cap in (0.002, 0.005, 0.01, 1.0):
            fd = np_.where(corr_feed, np_.minimum(np_.maximum(f0, al * np_.abs(mpre)), np_.maximum(cap, f0)), f0)
            fee_new = F.copy(); pnl_new = P.copy()
            Xn = K * np_.maximum(mt - fd, 0)
            fee_new[arb] = Xn[arb] * fd[arb]; pnl_new[arb] = -K[arb] * np_.maximum(mt[arb] ** 2 - fd[arb] ** 2, 0) / 2
            ret = ~arb & (fd > f0); fee_new[ret] = 0; pnl_new[ret] = 0
            net = apr(fee_new.sum() + pnl_new.sum())
            print(f"   {al:5.1f} {('none' if cap>=1 else f'{cap*1e4:.0f}'):>6s} | {net:6.2f} {net-base:+6.2f} | {V[ret].sum()/V.sum()*100:5.1f}%                  {Xn[arb].sum()/V[arb].sum()*100:5.1f}%")
