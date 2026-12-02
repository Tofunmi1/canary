#!/usr/bin/env python3
"""strategy lab: your strategy on real recorded days of the USDC/WETH pool.

  ./lab.py                       every strategy, TUNING days only
  ./lab.py MyStrategy            just that one, tuning days
  ./lab.py MyStrategy --final    also the HELD OUT days, and a verdict. recorded. you get one honest go

the only settings are which strategy and how much money (--capital, dollars). everything else comes from the day.
new strategy: copy test/lab/strategies/_Template.sol.txt
"""
import argparse, datetime, hashlib, json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent
LAB = ROOT / "test/lab"
STRATS = LAB / "strategies"
LEDGER = LAB / "holdout.log"
# fixed before any strategy ran on them: the four newest held out, everything older for tuning. day4..day7 were there
# from the start, day8..day19 were added (2026-11-30) to give tuning more to go on. same date rule, one every 14 days.
# the held out days and the pass rules did not change
TUNE, HOLDOUT = [f"day{i}" for i in range(19, 3, -1)], ["day3", "day2", "day1", "day0"]
NEED_WINS = 3  # of the 4 held out days


def discover():
    found = {}
    for f in sorted(STRATS.glob("*.sol")):
        for m in re.finditer(r"^(abstract\s+)?contract\s+(\w+)\s+is\s+", f.read_text(), re.M):
            if not m.group(1):
                found[m.group(2)] = f
    return found


def source_hash(path):
    """the strategy file plus every strategy file it builds on"""
    seen, todo = {}, [path]
    while todo:
        f = todo.pop()
        if f.name in seen:
            continue
        seen[f.name] = f.read_text()
        todo += [STRATS / m for m in re.findall(r'from\s+"\./(\w+\.sol)"', seen[f.name])]
    return hashlib.sha256("".join(seen[k] for k in sorted(seen)).encode()).hexdigest()[:16]


def check_days(days):
    calibrated = json.loads((LAB / "data/CALIBRATED.json").read_text())
    for d in days:
        raw = LAB / f"data/raw/{d}.json"
        if not raw.exists():
            sys.exit(f"{d} is not downloaded: MAINNET_RPC_URL=... python3 test/lab/data/fetch.py")
        if calibrated.get(d) != hashlib.sha256(raw.read_bytes()).hexdigest():
            sys.exit(f"{d} has not passed the replay check with this data: ./test/lab/calibrate.py --exact")
        sys.path.insert(0, str(LAB / "data"))
        from prepare import prepare
        prepare(d)


def run(job):
    name, file, day, capital = job
    env = dict(os.environ, LAB_STRATEGY=f"out/{file.name}/{name}.json", LAB_DAY=f"raw/{day}", LAB_CAPITAL_USD=str(capital))
    p = subprocess.run(["forge", "test", "--match-contract", "^LabRun$", "-vv", "--gas-limit", "18446744073709551615",
                        "--memory-limit", "8589934592"], cwd=ROOT, env=env, capture_output=True, text=True)
    out = {}
    for line in p.stdout.splitlines():
        m = re.match(r"\s*R (\w+)=(\S*)", line)
        if m:
            out[m.group(1)] = m.group(2) if m.group(1) == "firstError" else int(m.group(2))
    if "unwindFailed" not in out:
        return job, None, "\n".join([l for l in (p.stdout + p.stderr).splitlines() if "FAIL" in l or "rror" in l][:5])
    return job, out, None


def market(day):
    """what ETH did that day, from the pool's own swaps"""
    d = json.loads((LAB / f"data/raw/{day}.json").read_text())
    usd = lambda p: 1e12 / (p / 2 ** 96) ** 2
    path = [usd(d["before"]["sqrtP"])] + [usd(e["p"]) for e in d["events"] if e["k"] == 0]
    when = datetime.datetime.fromtimestamp(d["timestamp"], datetime.timezone.utc).date()
    return when, (path[-1] / path[0] - 1) * 100, (max(path) / min(path) - 1) * 100


def net(r):
    """% of starting money made or lost against holding, after gas"""
    return (r["end"] - r["gasCost"] - r["hold"]) / r["start"] * 100


def verdict(name, runs, base):
    """every reason it fails. empty = passes. runs / base: {day: result}"""
    why = []
    rs = list(runs.values())
    if any(r["errors"] or r["hookErrors"] or r["unwindFailed"] for r in rs):
        return ["it reverted somewhere: that is not the strategy you wrote, so its numbers mean nothing"]
    if any(r["liquidations"] for r in rs):
        why.append("got liquidated")
    if any(r["standIns"] for r in rs):
        why.append("uses the perp or borrowed liquidity stand-ins, which were never checked against a real venue")
    for label, days in (("held out", HOLDOUT), ("tuning", TUNE)):
        vh = [net(runs[d]) for d in days]
        vp = [net(runs[d]) - net(base[d]) for d in days]
        if sum(vh) <= 0:
            why.append(f"{label} days: does not beat holding on average ({sum(vh) / len(vh):+.3f}% a day)")
        if sum(vp) <= 0:
            why.append(f"{label} days: does not beat a full range position on average ({sum(vp) / len(vp):+.3f}% a day)")
        if days is HOLDOUT:
            for against, v in (("holding", vh), ("full range", vp)):
                wins = sum(x > 0 for x in v)
                if wins < NEED_WINS:
                    why.append(f"held out days: beats {against} on only {wins} of {len(v)}, needs {NEED_WINS}")
    return why


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*")
    ap.add_argument("--final", action="store_true", help="run the held out days too, give a verdict, record it")
    ap.add_argument("--capital", type=int, default=100_000, help="dollars, half in each token")
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args()

    found = discover()
    if a.final and len(a.names) != 1:
        sys.exit("--final takes exactly one strategy: looking at the held out days spends them for it")
    names = a.names or [n for n in found if n not in ("Hold", "FullRange")]
    unknown = [n for n in names if n not in found]
    if unknown:
        sys.exit(f"unknown: {', '.join(unknown)}\navailable: {', '.join(found)}")
    names = ["FullRange"] + [n for n in names if n != "FullRange"]
    days = TUNE + HOLDOUT if a.final else TUNE
    if subprocess.run(["forge", "build"], cwd=ROOT, capture_output=True).returncode:  # full build: the tests load artifacts
        subprocess.run(["forge", "build"], cwd=ROOT)
        sys.exit(1)
    check_days(days)

    earlier = []
    if a.final:
        sha = source_hash(found[names[-1]])
        if LEDGER.exists():
            earlier = [json.loads(l) for l in LEDGER.read_text().splitlines() if l]
            earlier = [e for e in earlier if e["strategy"] == names[-1]]
        # written BEFORE the run, so a look cant be taken back
        with LEDGER.open("a") as f:
            f.write(json.dumps({"strategy": names[-1], "source": sha, "capital": a.capital,
                                "when": datetime.datetime.now().isoformat(timespec="seconds")}) + "\n")

    jobs = [(n, found[n], d, a.capital) for d in days for n in names]
    print(f"{len(jobs)} runs, real days, ${a.capital:,}", file=sys.stderr)
    res, broken = {}, []
    with ThreadPoolExecutor(a.jobs) as pool:
        for (name, _, day, _), out, err in pool.map(run, jobs):
            if out is None:
                broken.append((name, day, err))
            else:
                res.setdefault(name, {})[day] = out
    for name, day, err in broken[:5]:
        print(f"RUN FAILED {name} {day}\n{err}")
    if broken:
        sys.exit(1)

    commit = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    dirty = bool(subprocess.run(["git", "status", "--porcelain", "."], cwd=ROOT, capture_output=True, text=True).stdout)
    for label, group in [("TUNING", TUNE)] + ([("HELD OUT", HOLDOUT)] if a.final else []):
        print(f"\n=== {label} days ({', '.join(group)}) | % of starting money, per day, after gas and attacks ===")
        print(f"{'strategy':<14}{'vs hold':>9}{'vs full':>9}{'days>hold':>10}{'days>full':>10}{'worst':>8}{'gas':>7}"
              f"{'txs':>5}{'attacked':>9}{'turned away':>12}{'max fall':>9}{'eth exp':>8}  notes")
        for n in names:
            rs = [res[n][d] for d in group]
            vh = [net(r) for r in rs]
            vp = [net(res[n][d]) - net(res["FullRange"][d]) for d in group]
            notes = []
            bad = sum(r["errors"] + r["hookErrors"] + r["unwindFailed"] for r in rs)
            if bad:
                first = next((r["firstError"] for r in rs if r["firstError"] not in ("0x", "")), "")
                notes.append(f"REVERTS x{bad} {first[:10]}")
            if sum(r["liquidations"] for r in rs):
                notes.append("LIQUIDATED")
            if sum(r["standIns"] for r in rs):
                notes.append("unchecked venue")
            if bad:  # no numbers at all for something that didnt run as written
                print(f"{n:<14}{'INVALID':>9}   {'; '.join(notes)}")
                continue
            k = len(rs)
            print(f"{n:<14}{sum(vh) / k:>+9.3f}{sum(vp) / k:>+9.3f}{f'{sum(x > 0 for x in vh)}/{k}':>10}"
                  f"{('-' if n == 'FullRange' else f'{sum(x > 0 for x in vp)}/{k}'):>10}{min(vh):>+8.2f}"
                  f"{sum(r['gasCost'] / r['start'] * 100 for r in rs) / k:>7.3f}{sum(r['txs'] for r in rs) // k:>5}"
                  f"{sum(r['attacked'] for r in rs):>9}"
                  f"{100 * sum(r['turnedAway'] for r in rs) / sum(r['trades'] for r in rs):>11.2f}%"
                  f"{max(r['worstFall'] / 1e16 for r in rs):>9.2f}{sum(r['exposure'] / 1e18 for r in rs) / k:>8.2f}"
                  f"  {'; '.join(notes)}")

    shown = days
    print("\nthe days, and each strategy on each (vs hold, %). 'move' is ETH start to end, 'range' low to high")
    cols = [n for n in names if not any(res[n][d]["errors"] + res[n][d]["hookErrors"] + res[n][d]["unwindFailed"] for d in shown)]
    if len(cols) > 4:
        cols = ["FullRange"]
    print(f"{'day':<6}{'date':<12}{'ETH move':>9}{'range':>7}" + "".join(f"{c[:13]:>15}" for c in cols))
    for d in shown:
        when, move, rng = market(d)
        print(f"{d:<6}{str(when):<12}{move:>+8.2f}%{rng:>6.2f}%" + "".join(f"{net(res[c][d]):>+15.3f}" for c in cols))

    if a.final:
        name = names[-1]
        why = verdict(name, res[name], res["FullRange"])
        looked = {e["source"] for e in earlier}
        if looked - {sha}:
            why.insert(0, f"the held out days were already seen by {len(looked - {sha})} OTHER version(s) of {name}: "
                          "they are tuning days for it now. fetch newer ones")
        print(f"\nVERDICT for {name} (source {sha}): {'PASS' if not why else 'FAIL'}")
        for w in why:
            print("  -", w)
        if not why:
            print("  passing means worth a small live trial. four days is little evidence, nothing more")
    else:
        print("\nno verdict on tuning days. when you are done changing it:  ./lab.py NAME --final")
    print(f"\ncode {commit}{' + uncommitted changes' if dirty else ''} | data: test/lab/data/MANIFEST.sha256 | "
          "assumes traders send what they really sent. 'unchecked venue' results are never a pass.")


if __name__ == "__main__":
    main()
