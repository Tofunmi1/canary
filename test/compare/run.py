#!/usr/bin/env python3
"""runs the comparison in PREREG.md and applies its pass rules.   ./test/compare/run.py <log dir>"""
import os, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOGS = Path(sys.argv[1])
WAD = 1e18
NAMES = ["idle", "wide", "narrow", "momentum", "MADE UP skilled"]
DAY = 4  # periods


def forge(label, fixed, skilled, edge):
    env = dict(os.environ, CMP="true", CMP_FIXED=str(fixed).lower(), CMP_SKILLED=str(skilled).lower(),
               CMP_EDGE_BP=str(edge), CMP_DAYS="20")
    env.pop("LAB_FORK_URL", None)
    out = subprocess.run(["forge", "test", "--match-contract", "CompareRun", "--gas-limit", "18446744073709551615",
                          "--memory-limit", "4294967296", "-vv"], cwd=ROOT, env=env, capture_output=True, text=True).stdout
    (LOGS / f"{label}.log").write_text(out)
    if "[PASS] test_compare" not in out:
        sys.exit(f"{label} failed, see {LOGS / (label + '.log')}")
    rows, wealth, end = {}, {}, None
    for line in out.splitlines():
        w = line.split()
        if not w:
            continue
        if w[0] == "ROW":
            rows.setdefault(int(w[1]), {})[int(w[2])] = (int(w[3]) / WAD, int(w[4]) / WAD, int(w[5]) / WAD)
        elif w[0] == "WEALTH":
            wealth[int(w[1])] = int(w[2]) / WAD
        elif w[0] == "END":
            end = [int(x) for x in w[2:]]
    return rows, wealth, end


def own(rows, n):
    """what the contracts gave out: per manager, sum of share x gap, in bp of the fund"""
    return [sum(r[i][0] * r[i][1] for r in rows.values() if i in r) * 1e4 for i in range(n)]


def rules(canary, fixed, n):
    """the four allocation rules, from the per manager returns of the fixed run. each returns per manager bp"""
    ps = sorted(set(canary) & set(fixed))
    out = {k: [0.0] * n for k in ("same money, split equally", "same money, chase", "equal 20%", "chase 20%")}
    for k, p in enumerate(ps):
        gap = [fixed[p][i][1] for i in range(n)]
        money = sum(canary[p][i][0] for i in range(n))
        past = ps[max(0, k - DAY):k]
        best = max(range(n), key=lambda i: sum(fixed[q][i][1] for q in past)) if past else None
        for label, total, chase in (("same money, split equally", money, False), ("same money, chase", money, True),
                                    ("equal 20%", 0.2, False), ("chase 20%", 0.2, True)):
            for i in range(n):
                w = (total if i == best else 0) if chase and best is not None else total / n
                out[label][i] += w * gap[i] * 1e4
    return out


def main():
    LOGS.mkdir(parents=True, exist_ok=True)
    res = {}
    for tag, skilled, edge in (("A", False, 5), ("B 1bp", True, 1), ("B 5bp", True, 5), ("B 20bp", True, 20)):
        n = 5 if skilled else 4
        c = forge(f"canary_{tag.replace(' ', '_')}", False, skilled, edge)
        f = forge(f"fixed_{tag.replace(' ', '_')}", True, skilled, edge)
        table = {"Canary": own(c[0], n), "fixed 1% each": own(f[0], n), **rules(c[0], f[0], n)}
        total = {k: sum(v) for k, v in table.items()}
        res[tag] = total
        money = [sum(r[i][0] for i in range(n) if i in r) for r in c[0].values()]
        print(f"\n=== scenario {tag}{' (primary)' if tag in ('A', 'B 5bp') else ' (reported only)'}"
              f"  periods {len(c[0])}, skipped pokes {c[2][2]}, refused actions {c[2][1]} (fixed run {f[2][1]})")
        print(f"  money Canary had with managers: start {money[0] * 100:.2f}%  average {sum(money) / len(money) * 100:.2f}%"
              f"  most {max(money) * 100:.2f}%  end {money[-1] * 100:.2f}%")
        print("  result for depositors, bp of the fund vs leaving it all in full range")
        print(f"  {'':<28}{'TOTAL':>9}" + "".join(f"{NAMES[i][:15]:>17}" for i in range(n)))
        for k, v in table.items():
            print(f"  {k:<28}{total[k]:>+9.2f}" + "".join(f"{x:>+17.2f}" for x in v))
        print("  Canary, per manager: end wealth " + "  ".join(f"{NAMES[i]} {c[1][i]:.2g}" for i in range(n)))
        print("                       share at end " +
              "  ".join(f"{NAMES[i]} {c[0][max(c[0])][i][0] * 100:.2f}%" for i in range(n)))

    a, b = res["A"], res["B 5bp"]
    F = a["fixed 1% each"]
    r1 = a["Canary"] >= min(F, 0) - 0.1 * abs(F)
    r2 = b["Canary"] > b["fixed 1% each"]
    r3 = b["Canary"] > b["same money, split equally"]
    loss = lambda x: max(0.0, -x)
    r4 = all(loss(t["Canary"]) <= 0.5 * loss(t[k]) for t in (a, b) for k in ("equal 20%", "chase 20%"))
    print()
    print(f"rule 1  A: no worse than fixed 1% (+10%)        {'PASS' if r1 else 'FAIL'}   {a['Canary']:+.2f} vs {F:+.2f}")
    print(f"rule 2  B: beats fixed 1%                       {'PASS' if r2 else 'FAIL'}   {b['Canary']:+.2f} vs {b['fixed 1% each']:+.2f}")
    print(f"rule 3  B: beats same money split equally       {'PASS' if r3 else 'FAIL'}   {b['Canary']:+.2f} vs {b['same money, split equally']:+.2f}")
    print(f"rule 4  at most half the 20% methods loss       {'PASS' if r4 else 'FAIL'}   (counts for little)")
    print("VERDICT:", "Canary's growth adds value" if r1 and r2 and r3 else "NOT shown that Canary's growth adds value")


if __name__ == "__main__":
    main()
