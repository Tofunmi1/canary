"""Build-time research, 2026-11-25 (part 4): can a pool-price push profit against PROPORTIONAL deposits and exits?  EXACT token accounting (v2 of this script).
(v1 used a shortcut that assumed the push and unwind swaps cancel; removing liquidity in between breaks that, so v1 overstated the attacker's gain and was discarded.)
Model: price starts at sqrt 1.  Liquidity = full-range background + the hook's single concentrated position, plus anything the attacker adds.  Swaps are exact-in with fee f,
integrated piecewise over the liquidity map (token1 = integral L ds, token0 = integral L d(1/s)); the fee stays in the pool.  All values in token1 at the TRUE price 1.
Exit-side attack: attacker owns fraction phi of the hook; push the price to s', exit phi of the hook at s' (receives its holdings there), swap back to price 1.
Deposit-side attack: push to s', add liquidity (pay the holdings at s'), swap back to 1, remove it.
usage: python3 -I proportional_research.py"""
import math
FULL_A, FULL_B = 1e-6, 1e6
def amounts(L, a, b, s): s = min(max(s, a), b); return L * (1 / s - 1 / b), L * (s - a)
class Pool:
    def __init__(self, positions, f): self.pos = dict(positions); self.f = f; self.s = 1.0
    def liq(self, s): return sum(L for (a, b, L) in self.pos.values() if a < s < b)
    def swap_to(self, target):
        """returns (d0, d1): attacker's token deltas (negative = pays), fee included, price moves to target."""
        s0 = self.s; lo, hi = min(s0, target), max(s0, target)
        pts = sorted(set([lo, hi] + [p for (a, b, L) in self.pos.values() for p in (a, b) if lo < p < hi]))
        n1 = 0.0; n0 = 0.0
        for u, v in zip(pts[:-1], pts[1:]):
            L = self.liq((u + v) / 2); n1 += L * (v - u); n0 += L * (1 / u - 1 / v)
        g = 1 / (1 - self.f); self.s = target
        return (n0, -n1 * g) if target > s0 else (-n0 * g, n1)       # up: pay token1, get token0; down: pay token0, get token1
    def remove(self, name, L):
        a, b, Lc = self.pos[name]; x, y = amounts(L, a, b, self.s); self.pos[name] = (a, b, Lc - L); return x, y
    def add(self, name, L):
        a, b, Lc = self.pos[name]; x, y = amounts(L, a, b, self.s); self.pos[name] = (a, b, Lc + L); return -x, -y
def val(d): return d[0] * 1.0 + d[1]
def hook_geom(kappa, w):
    a, b = (FULL_A, FULL_B) if w is None else (math.exp(-w / 2), math.exp(w / 2)); Lh = 1.0
    return a, b, Lh, Lh * (1 - kappa) / kappa
EPS = [x / 10000 for x in (5, 10, 20, 50, 100, 200, 300, 500, 800, 1200, 2000, 3500)]
def exit_attack(kappa, w, f, phi=1.0):
    a, b, Lh, Lbg = hook_geom(kappa, w); V0 = val(amounts(Lh, a, b, 1.0)); best = -1e9; arg = None
    for sign in (1, -1):
        for e in EPS:
            s1 = math.sqrt(1 + e) if sign > 0 else math.sqrt(1 - e)
            P = Pool({'bg': (FULL_A, FULL_B, Lbg), 'hook': (a, b, Lh)}, f)
            t0 = P.swap_to(s1); ex = P.remove('hook', phi * Lh); t1 = P.swap_to(1.0)
            net = (t0[0] + ex[0] + t1[0], t0[1] + ex[1] + t1[1]); pnl = (val(net) - phi * V0) / V0 * 100
            if pnl > best: best, arg = pnl, e * sign
    return best, arg
def deposit_attack(kappa, w, f, dep=0.5):
    a, b, Lh, Lbg = hook_geom(kappa, w); V0 = val(amounts(Lh, a, b, 1.0)); best = -1e9; arg = None
    for sign in (1, -1):
        for e in EPS:
            s1 = math.sqrt(1 + e) if sign > 0 else math.sqrt(1 - e)
            P = Pool({'bg': (FULL_A, FULL_B, Lbg), 'hook': (a, b, Lh)}, f)
            t0 = P.swap_to(s1); ad = P.add('hook', dep * Lh); t1 = P.swap_to(1.0); rm = P.remove('hook', dep * Lh)
            net = (t0[0] + ad[0] + t1[0] + rm[0], t0[1] + ad[1] + t1[1] + rm[1]); pnl = val(net) / (dep * V0) * 100
            if pnl > best: best, arg = pnl, e * sign
    return best, arg
CASES = ((0.01, 'tight (+-0.5%)'), (0.1, 'medium (+-5%)'), (0.5, 'wide (+-25%)'), (None, 'full range'))
print("=== Exit-side attack: best P&L over pushes up to 35%, % of the hook's value (attacker owns ALL of the hook, phi = 1; this is the worst case) ===")
print("every number is <= 0 if a push can never pay; the push shown is the one that gets closest to zero\n")
print(f"{'hook position':>16s} | {'fee':>6s} | " + " | ".join(f"hook share {int(k*100):>2d}%" for k in (0.01, 0.05, 0.2, 0.5, 0.9)))
worst = -1e9
for w, name in CASES:
    for fee, lab in ((0.0005, '0.05%'), (0.003, '0.30%')):
        row = []
        for k in (0.01, 0.05, 0.2, 0.5, 0.9):
            p, e = exit_attack(k, w, fee); worst = max(worst, p); row.append(f"{p:8.4f}% ({e*100:+5.1f}%)")
        print(f"{name:>16s} | {lab:>6s} | " + " | ".join(row))
print(f"\nlargest value found anywhere: {worst:.6f}% of the hook's value")
print("\n=== Same attack with phi = 0.3 (attacker owns 30% of the hook, others lose?) ===")
w2 = -1e9
for w, name in CASES:
    for fee in (0.0005, 0.003):
        for k in (0.05, 0.5):
            p, e = exit_attack(k, w, fee, phi=0.3); w2 = max(w2, p)
print(f"largest value found: {w2:.6f}% of the hook's value (phi = 0.3)")
print("\n=== Deposit-side attack (push, deposit proportionally, unpush, withdraw): best P&L as % of the deposit ===")
w3 = -1e9
for w, name in CASES:
    for fee, lab in ((0.0005, '0.05%'), (0.003, '0.30%')):
        for k in (0.05, 0.5):
            p, e = deposit_attack(k, w, fee); w3 = max(w3, p)
print(f"largest value found anywhere: {w3:.6f}% of the deposit")
