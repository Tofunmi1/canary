"""Does any active family beat its own passive shape? This is the test the current score cannot make.

The score pays the curator on x = h - yard, where `yard` is the FULL-RANGE twin. On a pegged pool full range earns
almost nothing, so every narrower band beats it: the score is paying for shape, not for decisions. The same thing
happens on volatile pools, where recentre and static at the same width post nearly identical truth scores
(ethusdc3000: recentre 0.3 = 6.84, static 0.3 = 6.78) -- so "recentring" is worth about nothing, and the score cannot
tell.

The honest benchmark for skill is the SAME SHAPE, held passively: what the strategy's average position would have
earned with no decisions at all. A strategy with skill beats that. A strategy that merely holds a shape does not.

The sweep already gives us the comparison: every family was run at the same widths as `static`. So static w is the
passive twin of recentre w and rorder w. `truth - static_truth` at the same width is a direct estimate of skill:
the direction-removed return attributable to the decisions, not the shape.

usage: python3 -I skill.py
"""
import json, glob, os, collections, re

POOLS = glob.glob(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab", "real", "pools", "sum_*.json"))

# pools Canary can actually use (no native ETH)
EXCLUDED = {"ethusdc3000", "ethlink3000", "ethuni3000", "ethusdt3000", "ethusdt500", "ethusdc500",
            "ethwbtc100", "ethwbtc500", "ethwbtc3000"}


def parse(name):
    m = re.match(r"^(static|recentre|rorder|vol|protect|cexprotect|trend)\s+([\d.]+)$", name)
    return (m.group(1), float(m.group(2))) if m else (None, None)


def load():
    out = collections.defaultdict(dict)
    for f in POOLS:
        d = json.load(open(f))
        pool = os.path.basename(f)[4:-5]
        for name, v in d["strategies"].items():
            fam, w = parse(name)
            if fam:
                out[pool][(fam, w)] = v
    return out


def main():
    data = load()
    print("skill = truth(active, width w) - truth(static, same width). positive means the decisions added something.\n")

    for scope, pools in (("ALL POOLS", sorted(data)),
                         ("ELIGIBLE ONLY (no native ETH)", [p for p in sorted(data) if p not in EXCLUDED])):
        print(f"=== {scope} ===")
        agg = collections.defaultdict(list)
        for pool in pools:
            for (fam, w), v in data[pool].items():
                if fam == "static":
                    continue
                base = data[pool].get(("static", w))
                if not base:
                    continue
                agg[fam].append((v["truth"] - base["truth"], v["raw"] - base["raw"], v["t_truth"]))
        print(f"{'family':12s} {'n':>3s} {'mean skill':>11s} {'median':>8s} {'mean raw skill':>14s} {'skills>0':>9s}")
        for fam in sorted(agg):
            s = agg[fam]
            skill = [a for a, _, _ in s]
            rawsk = [b for _, b, _ in s]
            pos = sum(1 for a in skill if a > 0)
            skill.sort()
            print(f"{fam:12s} {len(s):3d} {sum(skill)/len(skill):11.2f} {skill[len(skill)//2]:8.2f} "
                  f"{sum(rawsk)/len(rawsk):14.2f} {pos:6d}/{len(s):<3d}")
        print()

    print("=== the same-width pairs, pool by pool (truth) ===")
    print(f"{'pool':16s} {'width':>6s} {'static':>8s} {'recentre':>9s} {'skill':>8s} {'rorder':>8s} {'skill':>8s}")
    for pool in sorted(data):
        if pool in EXCLUDED:
            continue
        for w in sorted({w for (fam, w) in data[pool] if fam == "static"}):
            st = data[pool].get(("static", w))
            rc = data[pool].get(("recentre", w))
            ro = data[pool].get(("rorder", w))
            if not st:
                continue
            cs = f"{rc['truth']:9.2f} {rc['truth']-st['truth']:8.2f}" if rc else f"{'-':>9s} {'-':>8s}"
            os_ = f"{ro['truth']:8.2f} {ro['truth']-st['truth']:8.2f}" if ro else f"{'-':>8s} {'-':>8s}"
            print(f"{pool:16s} {w:6.2f} {st['truth']:8.2f} {cs} {os_}")


if __name__ == "__main__":
    main()
