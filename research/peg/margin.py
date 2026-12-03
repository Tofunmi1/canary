#!/usr/bin/env python3
"""The participation margin s = sigma / sigma_c, computed on our own recorded days.

Formula from Belokon & Berezovskiy (arXiv:2610.28863), Eq. (34):

    sigma_c^2 = 4 h B1 ,   B1 = f V / (sqrt(q) h L)      =>   sigma_c^2 = 4 f V / (sqrt(q) L)

with V volume per unit time, q the pool price and L the liquidity at the active tick. Every input is
observable on chain and nothing is fitted. B1 is estimated PATHWISE, hour by hour, as in their Section
5.1 (a ratio of window aggregates biases it by up to 2x).

Every quantity below is in the pool's own raw units, which is the only way the formula is dimensionally
right: V is USDC raw per hour and sqrt(q)*L is USDC raw (amount1 = L * delta sqrt(p)).

    s < 1  fees cover the loss at every width: provision can pay
    s > 1  no width is profitable at that competition level

usage: python3 -I margin.py
"""
import json, glob, math, os
from bisect import bisect_right

HERE = os.path.dirname(os.path.abspath(__file__))
DAYS = os.path.join(HERE, "..", "..", "test", "lab", "data", "raw")

FEE = 0.0005                        # the 0.05% tier, before the protocol's share
SPACING = 10                        # tick spacing
H = SPACING * math.log(1.0001)      # log width of one tick
Q96 = 2.0 ** 96
BARS_PER_HOUR = 4                   # 15 minute bars


def run(path):
    d = json.load(open(path))
    price = [int(x) for x in d["price"]]
    amount_in = [int(x) for x in d["amountIn"]]
    zero_for_one = d["zeroForOne"]
    kind, blocks = d["kind"], d["block"]
    # what actually reaches the providers: the protocol takes 1/protocolDiv of every fee
    div = d["protocolDiv"]
    f_eff = FEE * (1 - 1 / div) if div else FEE

    lo = [int(x) for x in d["seed_lo"]] + [int(x) for x in d["lo"]]
    hi = [int(x) for x in d["seed_hi"]] + [int(x) for x in d["hi"]]
    bounds = sorted(set(lo) | set(hi))
    idx = {b: i for i, b in enumerate(bounds)}
    delta = [0.0] * len(bounds)
    for a, b, L in zip(d["seed_lo"], d["seed_hi"], d["seed_L"]):
        delta[idx[int(a)]] += float(L)
        delta[idx[int(b)]] -= float(L)

    def prefix():
        out, acc = [], 0.0
        for v in delta:
            acc += v
            out.append(acc)
        return out

    pref = prefix()

    def active(tick):
        i = bisect_right(bounds, tick) - 1
        return pref[i] if i >= 0 else 0.0

    first, last = d["firstBlock"], d["lastBlock"]
    span = (last - first + 1) / 96.0

    def bar_of(block):
        return min(95, max(0, int((block - first) / span)))

    # per hour: total volume (USDC raw) and the pathwise B1 sum  f * v_i / (sqrt(q_i) h L_i)
    vol = {}
    b1_sum = {}
    liq = {}

    for i in range(len(kind)):
        if kind[i] == 1:
            delta[idx[int(d["lo"][i])]] += float(d["dL"][i])
            delta[idx[int(d["hi"][i])]] -= float(d["dL"][i])
            pref = prefix()
        elif amount_in[i] != 0:
            sp = price[i]
            q = (sp / Q96) ** 2                       # USDC raw per WETH raw
            tick = math.floor(math.log(q) / math.log(1.0001))
            L = active(tick)
            # volume in USDC raw, the numeraire
            v = amount_in[i] * q if zero_for_one[i] else amount_in[i]
            hr = bar_of(blocks[i]) // BARS_PER_HOUR
            vol[hr] = vol.get(hr, 0.0) + v
            if L > 0:
                b1_sum[hr] = b1_sum.get(hr, 0.0) + f_eff * v / (math.sqrt(q) * H * L)
                liq[hr] = L

    # realised variance per hour from the 96 oracle samples (15 minute bars).
    # oraclePrice is sqrtPriceX96, so log price = 2 * log(sqrtP / Q96). (An earlier version took
    # an extra square root here, which halved sigma and therefore quartered s: it read 0.99 instead
    # of the ~2 that the on-chain measurement and this corrected version both give.)
    logp = [2 * math.log(float(p) / Q96) for p in d["oraclePrice"]]
    steps = [logp[i] - logp[i - 1] for i in range(1, len(logp))]
    sig2_hour = sum(x * x for x in steps) / len(steps) * BARS_PER_HOUR

    b1 = sum(b1_sum.values()) / len(b1_sum)
    sig2_c = 4 * H * b1
    s = math.sqrt(sig2_hour / sig2_c)
    ann = 8760.0

    # the width the closed form asks for, eq (29): w*h = 8 g s^2 / (1 - s^2), as a +- price move
    def width(g):
        if s >= 1:
            return None                     # no width pays
        return 8 * g * s * s / (1 - s * s)

    return {
        "day": os.path.basename(path).split(".")[0],
        "s": s,
        "sigma": math.sqrt(sig2_hour * ann),
        "sigma_c": math.sqrt(sig2_c * ann),
        "w100k": width(8e-4),
        "w1m": width(8e-5),
        "liq": sorted(liq.values())[len(liq) // 2],
        "vol_hour": sum(vol.values()) / len(vol),
        "hours": len(b1_sum),
    }


def main():
    files = sorted(glob.glob(os.path.join(DAYS, "day*.lab.json")))
    rows = [run(f) for f in files]
    print(f"{'day':7s}{'sigma%':>8s}{'sigma_c%':>9s}{'s':>7s}{'w* $100k':>10s}{'w* $1M':>9s}"
          f"{'L':>11s}{'volume/day $':>15s}")
    for r in rows:
        w1 = "--" if r["w100k"] is None else f"{100 * r['w100k']:.2f}%"
        w2 = "--" if r["w1m"] is None else f"{100 * r['w1m']:.2f}%"
        print(f"{r['day']:7s}{100 * r['sigma']:8.1f}{100 * r['sigma_c']:9.1f}{r['s']:7.2f}"
              f"{w1:>10s}{w2:>9s}{r['liq']:11.2e}{r['vol_hour'] * 24 / 1e6:15,.0f}")
    ss = sorted(r["s"] for r in rows)
    n = len(ss)
    print(f"\nmedian s = {ss[n // 2]:.2f}   min {ss[0]:.2f}   max {ss[-1]:.2f}   "
          f"below 1: {sum(1 for x in ss if x < 1)}/{n}")
    print("sigma is annualised; w* is the half width the closed form asks for at that s and cost g")


if __name__ == "__main__":
    main()
