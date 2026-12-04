#!/usr/bin/env python3
"""Paired comparison of two lab strategies on the same 16 tuning days.

    python3 -I pair.py Peg Spot

Both arms are usually the same contract with one line changed (see test/lab/strategies/PegAnchor.sol),
so a paired test on identical days is the only clean way to read the difference. A pooled mean would be
dominated by the two trend days, which is the thing being questioned.

This runs forge itself rather than reading a saved file, so the numbers can be reproduced.
"""
import math
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
TUNE = [f"day{i}" for i in range(4, 20)]  # the 16 tuning days, matching lab.py
JOBS = 8


def source_of(name):
    """which artifact directory holds this contract: the file name, not the contract name"""
    for p in sorted(os.listdir(os.path.join(ROOT, "test/lab/strategies"))):
        if not p.endswith(".sol"):
            continue
        body = open(os.path.join(ROOT, "test/lab/strategies", p)).read()
        if re.search(r"contract\s+%s\s" % re.escape(name), body):
            return p
    raise SystemExit(f"no strategy file defines {name}")


def run(job):
    name, sol, day = job
    env = dict(os.environ, LAB_STRATEGY=f"out/{sol}/{name}.json", LAB_DAY=f"raw/{day}", LAB_CAPITAL_USD="100000")
    p = subprocess.run(
        ["forge", "test", "--match-contract", "^LabRun$", "-vv", "--gas-limit", "18446744073709551615",
         "--memory-limit", "8589934592"],
        cwd=ROOT, env=env, capture_output=True, text=True,
    )
    kv = dict(re.findall(r"\s*R (\w+)=(\d+)", p.stdout))
    if "end" not in kv:
        raise SystemExit(f"{name} {day} produced no result:\n" + "\n".join(p.stdout.splitlines()[-8:]))
    return name, day, {k: int(v) for k, v in kv.items()}


def net(r):
    return (r["end"] - r["gasCost"] - r["hold"]) / r["start"] * 100


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    a, b = sys.argv[1], sys.argv[2]
    sols = {a: source_of(a), b: source_of(b)}
    if subprocess.run(["forge", "build"], cwd=ROOT, capture_output=True).returncode:
        raise SystemExit("forge build failed")

    jobs = [(n, sols[n], d) for d in TUNE for n in (a, b)]
    got = {}
    with ThreadPoolExecutor(max_workers=JOBS) as pool:
        for name, day, kv in pool.map(run, jobs):
            got.setdefault(day, {})[name] = kv

    print(f"{'day':7s}{a:>10s}{b:>10s}{'diff':>9s}")
    diffs = []
    for d in TUNE:
        na, nb = net(got[d][a]), net(got[d][b])
        diffs.append(na - nb)
        print(f"{d:7s}{na:10.3f}{nb:10.3f}{na - nb:9.3f}")

    n = len(diffs)
    mean = sum(diffs) / n
    sd = math.sqrt(sum((x - mean) ** 2 for x in diffs) / (n - 1))
    t = mean / (sd / math.sqrt(n)) if sd else 0.0
    print(f"\nmean difference {mean:+.3f} points a day, sd {sd:.3f}, t {t:.2f} on {n - 1} df")
    print(f"days {a} beats {b}: {sum(1 for x in diffs if x > 0)}/{n}")
    print("read the mean against holding before believing the difference: two negatives are still negative")


if __name__ == "__main__":
    main()
