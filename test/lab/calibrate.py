#!/usr/bin/env python3
"""replay every fetched day and hold it against the pass marks in CALIBRATION.md.  ./test/lab/calibrate.py [--diagnose]"""
import json, os, re, subprocess, sys
from pathlib import Path

LAB = Path(__file__).resolve().parent
ROOT = LAB.parents[1]
sys.path.insert(0, str(LAB / "data"))
from prepare import prepare

exact = "--exact" in sys.argv
rows, failed = [], False
days = [p for p in (LAB / "data/raw").glob("day*.json") if re.fullmatch(r"day\d+\.json", p.name)]
for src in sorted(days, key=lambda p: int(p.stem[3:])):
    info = prepare(src.stem)
    env = dict(os.environ, LAB_REPLAY=f"test/lab/data/raw/{src.stem}.replay.json", LAB_EXACT=str(exact).lower())
    p = subprocess.run(["forge", "test", "--match-contract", "^CalibrateTest$", "-vv", "--gas-limit",
                        "18446744073709551615", "--memory-limit", "8589934592"], cwd=ROOT, env=env,
                       capture_output=True, text=True)
    vals, ranges = {}, []
    for line in dict.fromkeys(l.strip() for l in p.stdout.splitlines()):
        if not line.startswith("C "):
            continue
        kv = dict(x.split("=") for x in line[2:].split())
        if "range" in kv:
            ranges.append(kv)
        else:
            vals.update({k: int(v) for k, v in kv.items()})
    if "amounts" not in vals or len(ranges) != 6:
        print(src.stem, "DID NOT RUN\n", p.stdout[-1500:])
        failed = True
        continue
    worst_range = max(max(int(r["fee0"]), int(r["fee1"])) for r in ranges) / 1e18
    checks = {
        "tick": vals["tickFar"] == 0 and vals["tickOff"] <= 0.001 * vals["swaps"],
        "price": vals["priceErr"] / 1e18 <= 1e-9,
        "liquidity": vals["liqOff"] == 0,
        "range fees": worst_range <= 0.001,
        "pool fees": max(vals["global0"], vals["global1"]) / 1e18 <= 0.001,
        "amounts": vals["amounts"] / 1e18 <= 1e-6,
    }
    bad = [k for k, ok in checks.items() if not ok]
    failed |= bool(bad)
    rows.append((src.stem, vals["swaps"], vals["tickOff"], vals["tickFar"], vals["liqOff"], vals["priceErr"] / 1e18,
                 worst_range, max(vals["global0"], vals["global1"]) / 1e18, vals["amounts"] / 1e18,
                 "pass" if not bad else "FAIL " + ",".join(bad),
                 (vals["exactIn"], vals["exactOut"], vals["limited"]), info["sha256"][:12]))

print(f"{'day':<6}{'swaps':>7}{'tick off':>14}{'far':>5}{'liq off':>8}{'price err':>11}{'range fee':>11}{'pool fee':>10}"
      f"{'amounts':>10}  result" + ("   [swaps reproduced to the wei: as exact in + exact out + price limited]" if exact else ""))
for r in rows:
    day, n, off, far, liq, pe, rf, pf, am, res, ex, sha = r
    print(f"{day:<6}{n:>7}{f'{off} ({100 * off / n:.3f}%)':>14}{far:>5}{liq:>8}{pe:>11.1e}{rf:>11.1e}{pf:>10.1e}{am:>10.1e}  {res}"
          + (f"   [{sum(ex)}/{n} = {ex[0]} + {ex[1]} + {ex[2]}]" if exact else "") + f"  data {sha}")
if exact:
    # what lab.py is allowed to use: days that passed, pinned to the exact data they passed with
    ok = {r[0]: prepare(r[0])["sha256"] for r in rows if r[9] == "pass"}
    (LAB / "data/CALIBRATED.json").write_text(json.dumps(ok, indent=1) + "\n")
sys.exit(1 if failed else 0)
