"""Exact-liquidity replay input. usage: python3 segmentize.py swaps.json liq.json out.json
Rebuilds the pool's per-tick liquidity from ModifyLiquidity events, walks every swap's price path across initialized ticks, and writes one pseudo-swap
per constant-liquidity segment (a0/a1 = net input of that segment, L = that segment's liquidity). real_replay.py / stable_replay.py can then read the file
unchanged and their fee model (share = L_pos/(L_seg+L_pos)) is exact instead of using the post-swap liquidity in the Swap event.
Validation printed: reconstructed vs actual swap input, per swap."""
import sys, json, bisect, math
import numpy as np
swaps = json.load(open(sys.argv[1])); liq = json.load(open(sys.argv[2]))
def sgn(v):
    v &= (1 << 128) - 1
    return v - (1 << 128) if v >= (1 << 127) else v
S = swaps["rows"]; E = liq["rows"]                 # E: (blk, idx, tickLower, tickUpper, dL)
first = (S[0][0], S[0][1])
net = {}
ei = 0
while ei < len(E) and (E[ei][0], E[ei][1]) < first:
    _, _, tl, tu, d = E[ei]; net[tl] = net.get(tl, 0) + d; net[tu] = net.get(tu, 0) - d; ei += 1
print(f"{ei} liquidity events before the window; {len(E)-ei} inside; initialized ticks at start {sum(1 for v in net.values() if v)}")
T = []; B = []; P = []; dirty = True
def rebuild():
    global T, B, P
    T = sorted(t for t, v in net.items() if v != 0)
    B = [math.sqrt(1.0001 ** t) for t in T]
    acc = 0; P = []
    for t in T: acc += net[t]; P.append(acc)
out = []; s_prev = S[0][4] / 2.0 ** 96
act_in = []; rec_in = []
for r in S[1:]:
    key = (r[0], r[1])
    while ei < len(E) and (E[ei][0], E[ei][1]) < key:
        _, _, tl, tu, d = E[ei]; net[tl] = net.get(tl, 0) + d; net[tu] = net.get(tu, 0) - d; ei += 1; dirty = True
    if dirty: rebuild(); dirty = False
    s1 = r[4] / 2.0 ** 96; s0 = s_prev
    if s1 == s0: continue
    a0 = abs(sgn(r[2])); a1 = abs(sgn(r[3])); down = s1 < s0
    rec = 0.0
    if down:
        i = bisect.bisect_left(B, s0) - 1; s = s0
        while s > s1:
            lo = max(B[i], s1) if i >= 0 else s1; L = P[i] if i >= 0 else 0
            x = L * (1 / lo - 1 / s) if L > 0 else 0.0; rec += x
            out.append((r[0], r[1], int(x), 0, int(lo * 2.0 ** 96), int(L), r[6], r[7])); s = lo; i -= 1
        act_in.append(a0); rec_in.append(rec)
    else:
        i = bisect.bisect_right(B, s0) - 1; s = s0
        while s < s1:
            hi = min(B[i + 1], s1) if i + 1 < len(B) else s1; L = P[i] if i >= 0 else 0
            y = L * (hi - s) if L > 0 else 0.0; rec += y
            out.append((r[0], r[1], 0, int(y), int(hi * 2.0 ** 96), int(L), r[6], r[7])); s = hi; i += 1
        act_in.append(a1); rec_in.append(rec)
    s_prev = s1
act = np.array(act_in); rec = np.array(rec_in)
ok = act > 0; rel = np.abs(rec[ok] - act[ok]) / act[ok]
print(f"{len(act)} price-moving swaps -> {len(out)} constant-liquidity segments")
print(f"reconstructed input / actual input: total {rec.sum()/act.sum():.5f}; per-swap relative error median {np.median(rel):.2e}, p90 {np.percentile(rel,90):.2e}, p99 {np.percentile(rel,99):.2e}; swaps within 1%: {(rel<0.01).mean()*100:.2f}%")
json.dump({"t0": swaps["t0"], "t1": swaps["t1"], "b0": swaps["b0"], "b1": swaps["b1"], "rows": out}, open(sys.argv[3], "w"))
