#!/usr/bin/env python3
"""runs the tests in PREREG.md, applies its pass rules and writes what the website shows.
    ./test/evidence/run.py                 run everything (several minutes, needs test/lab/data/raw)
    ./test/evidence/run.py <log dir>       only re-read logs already there (runA.log to runD.log, rough100.log rough300.log rough500.log, tail.log)"""
import json, os, re, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "app" / "src" / "evidence" / "results.json"
WAD = 1e18


def forge(log, match, extra):
    env = dict(os.environ, **extra)
    env.pop("LAB_FORK_URL", None)
    out = subprocess.run(["forge", "test", "--match-contract", match, "--gas-limit", "18446744073709551615",
                          "--memory-limit", "8589934592", "-vv"], cwd=ROOT, env=env, capture_output=True, text=True).stdout
    log.write_text(out)


def strategies(text):
    rows, periods = [], None
    for line in text.splitlines():
        w = line.strip().split("|")
        if w[0] == "RESULT":
            name = w[1]
            today, hi_t, strict, hi_s, raw, counted, _, managed, reserve, hi_r, paid, hi_p = [int(x) for x in w[2:14]]
            rows.append({"name": name, "today": today / WAD, "todayPeak": hi_t / WAD, "strict": strict / WAD,
                         "strictPeak": hi_s / WAD, "reserve": reserve / WAD, "reservePeak": hi_r / WAD,
                         "paid": paid / WAD, "paidPeak": hi_p / WAD,
                         "versusReserve": raw / WAD, "managed": managed / WAD, "periods": counted})
        if w[0] == "END":
            periods = int(w[2]) if w[1] == "periods" else int(w[2].split()[1])  # "END|rough| size periods skipped"
    if len(rows) != 5 or periods is None:
        sys.exit("a score run is missing results")
    return rows, periods


def rules(rows, key):
    by = {r["name"]: r for r in rows}
    copy, frozen, edge = by["Reserve copy"][key], by["Frozen range"][key], by["Invented edge"][key]
    behind = [r["name"] for r in rows if r["versusReserve"] < 0 and r[key] > 2.0]
    return {
        "P1": 0.80 <= copy <= 1.25,
        "P2": frozen <= 1.25,
        "P3": edge > 1.25 and edge > copy,
        "P4": not behind,
        "P4names": behind,
    }


def weak_spots(first, second, key):
    """the second round's rules, W1 to W3"""
    a = {r["name"]: r for r in first}
    c = {r["name"]: r for r in second}
    paid = [r["name"] for r in second if r["name"].startswith("Bad start") and r["versusReserve"] <= 0 and r[key] > 1.25]
    return {
        "W1": not paid,
        "W1names": paid,
        "W2": c["Better unmoved range"][key] > 1.25,
        "W3": c["Bad start, then frozen range"][key] <= 1.25 * a["Frozen range"][key],
        "W4": all(r[key] <= 1.25 for r in second if r["name"].startswith("Parked")),
    }


def contract_check(texts):
    """the contract now runs "reserve, paid". how far its own number was from the formula tested here, every period"""
    compared, worst = 0, 0
    for t in texts:
        for line in t.splitlines():
            w = line.strip().split("|")
            if w[0] == "CONTRACT":
                compared += int(w[2])
                worst = max(worst, int(w[4]))
    return {"periodsCompared": compared, "worstGap": worst / WAD}


def rough_rules(runs, key):
    """round three: R1 parked money cant gain, R2 a reserve copy holds, in a market of nothing but jumps"""
    by = [{r["name"]: r for r in run["strategies"]} for run in runs]
    if any(row["periods"] == 0 for b in by for row in b.values()):
        sys.exit("a rough run has a strategy that was never scored")
    return {
        "R1": all(b[n][key] <= 1.25 for b in by for n in b if n.startswith("Parked")),
        "R2": all(0.80 <= b["Reserve copy"][key] <= 1.25 for b in by),
    }


def tail(text):
    out, cur = [], None
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("price "):
            cur = {"jump": s}
            out.append(cur)
        m = re.match(r"(strategy holds|extra loss).*?(-?\d+)$", s)
        if m and cur is not None:
            cur["holds" if m.group(1) == "strategy holds" else "extra"] = int(m.group(2))
    passed = "2 passed; 0 failed" in text
    if len(out) != 2:
        sys.exit("the crash test is missing results")
    # holds: hundredths of a percent. extra: millionths of the fund
    return [{"jump": r["jump"], "holdsShare": r["holds"] / 10_000, "extraShare": r["extra"] / 1e6} for r in out], passed


def main():
    if len(sys.argv) > 1:
        logs = Path(sys.argv[1])
    else:
        logs = Path(tempfile.mkdtemp(prefix="canary-evidence-"))
        for s in "ABCD":
            forge(logs / f"run{s}.log", "^EvidenceRun$", {"EVIDENCE": s})
        for m in ("100", "300", "500"):
            forge(logs / f"rough{m}.log", "^RoughRun$", {"ROUGH_BPS": m})
        forge(logs / "tail.log", "^TailLossTest$", {})
    a, periods = strategies((logs / "runA.log").read_text())
    b, _ = strategies((logs / "runB.log").read_text())
    c, _ = strategies((logs / "runC.log").read_text())
    # the three unmoved ones only run in A. B's strategies are judged by P4
    rows = a + b
    d, _ = strategies((logs / "runD.log").read_text())
    parked = [r for r in d if r["name"].startswith("Parked")]  # the rest of run D only fills slots
    c = c + parked
    rough = [{"jump": int(m) / 10_000, "strategies": strategies((logs / f"rough{m}.log").read_text())[0]}
             for m in ("100", "300", "500")]
    keys = ("today", "strict", "reserve", "paid")
    every_log = [(logs / f"run{s}.log").read_text() for s in "ABCD"] + [(logs / f"rough{m}.log").read_text() for m in ("100", "300", "500")]
    result_extra = {"contractCheck": contract_check(every_log)}
    result = {"periods": periods, "days": 20, "strategies": rows, "weakSpotRuns": c,
              "rough": rough, **result_extra,
              "rules": {k: {**rules(rows, k), **weak_spots(rows, c, k), **rough_rules(rough, k)} for k in keys}}
    result["tail"], result["tailPassed"] = tail((logs / "tail.log").read_text())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(result, indent=1) + "\n")
    for key, label in (("today", "old score"), ("strict", "own first move"), ("reserve", "reserve only"), ("paid", "reserve, paid (now in the contract)")):
        r = result["rules"][key]
        broke = r["P4names"] + r["W1names"]
        print(f"{label:15s} " + "  ".join(f"{p} {'pass' if r[p] else 'FAIL'}" for p in ("P1", "P2", "P3", "P4", "W1", "W2", "W3", "W4", "R1", "R2")),
              f"(broken by: {', '.join(broke)})" if broke else "")
    print(f"{'strategy':30s} {'vs reserve':>11s} {'today':>8s} {'stricter':>9s} {'reserve':>8s} {'its peak':>8s}")
    for r in rows + c:
        print(f"{r['name']:30s} {r['versusReserve'] * 100:+10.2f}% {r['today']:8.3f} {r['strict']:9.3f}"
              f" {r['reserve']:8.3f} {r['paid']:8.3f}")
    print("contract vs tested formula:", result["contractCheck"])
    print("crash test:", "pass" if result["tailPassed"] else "FAIL", result["tail"])
    print("wrote", OUT.relative_to(ROOT))


if __name__ == "__main__":
    main()
