#!/usr/bin/env python3
"""The hook's own margin reading, recomputed from a recorded day, so the Solidity and the offline screen can be compared.

`margin.py` estimates sigma and sigma_c separately, hour by hour, with a 15 minute oracle for the variance.
`LogicSleeves.marginS2()` does the same arithmetic in the form the chain can hold: one packed sample per bar, the
tick at the end of the bar and the fee earned inside it, then

    s^2 = sum((dtick * ln(1.0001))^2) / (4 * sum(feeNorm))
    feeNorm = (token1 fees per unit active liquidity) / sqrt(q)

This file computes exactly that, from the same day files, and prints it next to margin.py's s. The point is not that
they agree to three decimals -- they are different estimators of a noisy quantity -- but that they land in the same
place. If the chain's version read 100x lower, the gate would never refuse anything and would be decoration.

usage: python3 -I onchain.py
"""
import glob, json, math, os
from bisect import bisect_right

HERE = os.path.dirname(os.path.abspath(__file__))
DAYS = os.path.join(HERE, "..", "..", "test", "lab", "data", "raw")

FEE = 0.0005
SPACING = 10
LN_TICK = math.log(1.0001)
Q96 = 2.0 ** 96
BLOCKS_PER_HOUR = 300            # the lab records one day as roughly 7200 blocks
BARS = 24                        # hourly, the hook's default bar


def run(path):
    d = json.load(open(path))
    price = [int(x) for x in d["price"]]
    amount_in = [int(x) for x in d["amountIn"]]
    zero_for_one = d["zeroForOne"]
    kind, blocks = d["kind"], d["block"]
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

    # prefix sums of the liquidity delta, rebuilt after every change like margin.py does
    pref = []

    def rebuild():
        acc = 0.0
        pref.clear()
        for v in delta:
            acc += v
            pref.append(acc)

    rebuild()

    def liq(tick):
        i = bisect_right(bounds, tick) - 1
        return pref[i] if i >= 0 else 0.0

    first = d["firstBlock"]

    def bar_of(block):
        return min(BARS - 1, max(0, (block - first) // BLOCKS_PER_HOUR))

    # walking the events: liquidity changes move the prefix, swaps add fees and leave a price
    tick_at_bar = {}
    fee_at_bar = {}
    q_at_bar = {}
    for i in range(len(kind)):
        if kind[i] == 1:
            delta[idx[int(d["lo"][i])]] += float(d["dL"][i])
            delta[idx[int(d["hi"][i])]] -= float(d["dL"][i])
            rebuild()
        elif amount_in[i] != 0:
            sp = price[i]
            q = (sp / Q96) ** 2
            tick = math.floor(math.log(q) / LN_TICK)
            L = liq(tick)
            bar = bar_of(blocks[i])
            # fees in token1 raw, per unit of active liquidity
            fee1 = (amount_in[i] * q * f_eff) if zero_for_one[i] else (amount_in[i] * f_eff)
            if L > 0:
                fee_at_bar[bar] = fee_at_bar.get(bar, 0.0) + fee1 / L
            tick_at_bar[bar] = tick
            q_at_bar[bar] = q

    bars = sorted(tick_at_bar)
    # the hook samples at bar ends and charges each sample the fee earned since the previous one
    sum_tick_sq = 0.0
    sum_fee = 0.0
    for k in range(1, len(bars)):
        t0, t1 = tick_at_bar[bars[k - 1]], tick_at_bar[bars[k]]
        dt = t1 - t0
        # the fee for the interval belongs to bar k, and is normalised by the bar's own price
        fee = fee_at_bar.get(bars[k], 0.0) / math.sqrt(q_at_bar[bars[k]])
        sum_tick_sq += (dt * LN_TICK) ** 2
        sum_fee += fee

    s2 = sum_tick_sq / (4 * sum_fee) if sum_fee > 0 else float("inf")
    return {"day": os.path.basename(path).split(".")[0], "s": math.sqrt(s2), "bars": len(bars) - 1}


def main():
    files = sorted(glob.glob(os.path.join(DAYS, "day*.lab.json")))
    rows = [run(f) for f in files]
    print(f"{'day':7s}{'hook s':>8s}{'bars':>6s}")
    for r in rows:
        print(f"{r['day']:7s}{r['s']:8.2f}{r['bars']:6d}")
    ss = sorted(r["s"] for r in rows)
    n = len(ss)
    print(f"\nmedian s = {ss[n // 2]:.2f}   min {ss[0]:.2f}   max {ss[-1]:.2f}   "
          f"below 1: {sum(1 for x in ss if x < 1)}/{n}")


if __name__ == "__main__":
    main()
