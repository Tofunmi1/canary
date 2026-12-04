"""JIT lane on real swaps (research): the hook adds a tight position (width W around the pre-swap price) in beforeSwap and removes it in
afterSwap, only for swaps its classifier calls NOT arbitrage and above a size floor. Per swap gain = sum over segments inside the JIT
range of share * (fee + LP markout at the reference mark), share = Lj / (Lj + L_seg); minus gas. No position is held between swaps.
usage: DEC=-12 [ORCDEV=0.005] python3 -I jit.py swaps.json ref.npz [USD1PER=1e-6]"""
import sys, os
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'flow.py')).read()
exec(compile(src[:src.index("# segment-level token1 P&L")], 'flow_head', 'exec'))
usd = float(os.environ.get('USD1PER', '1e-6'))               # USD per raw token1
out1 = np.where(a0 > 0, a0 * s * sp, 0.0); out0 = np.where(a1 > 0, a1 / (s * sp), 0.0)
inval = np.where(a0 > 0, a0 * q, a1)
pnl = np.where(a0 > 0, a0 * q - out1, a1 - out0 * q)
fin = np.where(a0 > 0, a0 * fee / (1 - fee) * q, a1 * fee / (1 - fee))
sid = np.cumsum(np.r_[0, (blk[1:] != blk[:-1]) | (idx[1:] != idx[:-1])]); n = sid.max() + 1
first = np.r_[0, np.where(np.diff(sid) > 0)[0] + 1]
tok0 = a0[first] > 0
mtrue = np.log(sp[first] ** 2 / q[first]); mpre = np.log(sp[first] ** 2 / qf[first])
corr_true = ((mtrue > 0) & tok0) | ((mtrue < 0) & ~tok0)
corr_feed = ((mpre > 0) & tok0) | ((mpre < 0) & ~tok0)
V = np.bincount(sid, weights=inval, minlength=n) * usd        # swap size, USD
s0 = sp[first][sid]                                            # pre-swap sqrt price of each segment's swap
print(f"{os.path.basename(path)}: {n} swaps; median swap ${np.median(V):,.0f}, p90 ${np.percentile(V,90):,.0f}, p99 ${np.percentile(V,99):,.0f}; feed dev {DEV*100:g}%")
for W in (0.0005, 0.001):                                      # JIT price width
    for C in (1e6, 5e6):
        Lj = 2 * (C / usd) / (s0 * W)                          # liquidity from capital C (token1 raw) over a band of price width W
        inr = np.abs(s * s / (s0 * s0) - 1) <= W / 2
        share = np.where(inr, Lj / (Lj + L), 0.0)
        G = np.bincount(sid, weights=share * (fin + pnl), minlength=n) * usd      # USD gain per swap if JIT'd
        for cls_name, nonarb in (('perfect classifier', ~corr_true), (f'feed {DEV*100:g}%/1h', ~corr_feed)):
            for gas in (5, 15):
                for vmin in (0, 20000, 100000):
                    use = nonarb & (V >= vmin)
                    net = G[use] - gas
                    tot = net.sum() / YRS / C * 100
                    print(f"  W {W*100:.2f}% C ${C/1e6:g}M {cls_name:20s} gas ${gas:2d} swap>=${vmin/1e3:>3.0f}k: JIT on {use.mean()*100:4.1f}% of swaps -> {tot:7.2f}% APR on C (gross {G[use].sum()/YRS/C*100:6.2f}%)")
