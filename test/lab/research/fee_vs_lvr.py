#!/usr/bin/env python3
"""is there anything to time? per 15 minutes, per unit of active liquidity: what LPs earned in fees against what they
lost to price moves (LVR = variance / (4 sqrt price), in dollars), and whether the recent past says anything about
the next 15 minutes. TUNING days only: the held out days are never opened here.

    ./test/lab/research/fee_vs_lvr.py day4 day5 ...
"""
import json, math, sys
from pathlib import Path

RAW = Path(__file__).resolve().parents[1] / "data/raw"
HELD_OUT = {"day0", "day1", "day2", "day3"}
BAR = 75  # blocks


def bars(name):
    if name in HELD_OUT:
        sys.exit(f"{name} is held out")
    d = json.loads((RAW / f"{name}.json").read_text())
    n = d["before"]["feeProtocol"] % 16
    keep = 1 - 1 / n if n else 1
    count = (d["end"] - d["start"] + 1) // BAR
    fee = [0.0] * count
    close = [None] * count
    for e in d["events"]:
        if e["k"] != 0:
            continue
        i = (e["b"] - d["start"]) // BAR
        if i >= count:
            continue
        s = e["p"] / 2 ** 96  # sqrt(weth wei per usdc unit)
        paid_usdc = e["a0"] if e["a0"] > 0 else e["a1"] / (s * s)
        if e["L"]:
            fee[i] += paid_usdc * 5e-4 * keep / e["L"]
        close[i] = s
    s = d["before"]["sqrtP"] / 2 ** 96
    out = []
    for i in range(count):
        new = close[i] or s
        ret = 2 * math.log(new / s)  # log return of the price
        lvr = ret * ret / (4 * (s + new) / 2)
        out.append((fee[i], lvr))
        s = new
    return out


def main():
    days = sys.argv[1:]
    data = {d: bars(d) for d in days}
    unit = 1e6  # scale so the numbers are readable
    print(f"{'day':<7}{'fees':>10}{'lvr':>10}{'fees/lvr':>10}")
    for d, b in data.items():
        f, l = sum(x[0] for x in b), sum(x[1] for x in b)
        print(f"{d:<7}{f * unit:>10.3f}{l * unit:>10.3f}{f / l:>10.2f}")
    F = sum(x[0] for b in data.values() for x in b)
    L = sum(x[1] for b in data.values() for x in b)
    print(f"{'all':<7}{F * unit:>10.3f}{L * unit:>10.3f}{F / L:>10.2f}")

    print("\nprovide only when the last W bars had fees > k x lvr. 'edge' = fees - lvr collected, same units")
    print(f"{'W':>4}{'k':>6}{'time in':>9}{'edge gated':>12}{'edge always':>12}{'days gated beats always':>25}{'days gated > 0':>16}")
    for W in (4, 8, 16, 32):
        for k in (0.8, 1.0, 1.5, 2.0):
            gated, always, on, total, better, positive = 0.0, 0.0, 0, 0, 0, 0
            for b in data.values():
                g = a = 0.0
                for t in range(W, len(b)):
                    past_f = sum(x[0] for x in b[t - W:t])
                    past_l = sum(x[1] for x in b[t - W:t])
                    edge = b[t][0] - b[t][1]
                    a += edge
                    total += 1
                    if past_f > k * past_l:
                        g += edge
                        on += 1
                gated += g
                always += a
                better += g > a
                positive += g > 0
            print(f"{W:>4}{k:>6.1f}{100 * on / total:>8.0f}%{gated * unit:>12.3f}{always * unit:>12.3f}"
                  f"{f'{better}/{len(data)}':>25}{f'{positive}/{len(data)}':>16}")


if __name__ == "__main__":
    main()
