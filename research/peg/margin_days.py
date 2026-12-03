#!/usr/bin/env python3
"""Write the 20 recorded days' margin readings for the evidence page, both estimators, one row per day.

`margin.py` is the 15-minute oracle estimator used in Result 15. `onchain.py` is the same arithmetic in the shape the
hook holds it (hourly packed samples), which is what `LogicSleeves.marginS2()` computes. The page shows both so the
two numbers can be read against each other rather than one being presented as the truth.

usage: python3 -I margin_days.py
"""
import glob, importlib.util, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "app", "src", "evidence", "margin.json")


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def main():
    screen = load("screen", os.path.join(HERE, "margin.py"))
    hook = load("hook", os.path.join(HERE, "onchain.py"))
    files = sorted(glob.glob(os.path.join(screen.DAYS, "day*.lab.json")))
    rows = []
    raw = []
    for f in files:
        a = screen.run(f)
        b = hook.run(f)
        # 3 decimals, not 2: a day at 1.004 has to be readable as refused rather than printed as a flat 1.00
        rows.append({"day": a["day"], "screen": round(a["s"], 3), "hook": round(b["s"], 3),
                     # decided on the unrounded reading. a day at 1.004 prints as 1.00 and is still refused
                     "screenOk": a["s"] <= 1, "hookOk": b["s"] <= 1,
                     "sigma": round(100 * a["sigma"], 1), "sigmaC": round(100 * a["sigma_c"], 1)})
        raw.append((a["s"], b["s"]))
    rows.sort(key=lambda r: int(r["day"][3:]))
    ss = sorted(x for x, _ in raw)
    hh = sorted(y for _, y in raw)
    data = {
        "days": rows,
        # the counts are on the unrounded readings: a day at 0.999 is not a refusal, however it prints
        "screenMedian": round(ss[len(ss) // 2], 2),
        "hookMedian": round(hh[len(hh) // 2], 2),
        "screenRefused": sum(1 for x in ss if x > 1),
        "hookRefused": sum(1 for y in hh if y > 1),
        "pegged": 0.50,
    }
    with open(OUT, "w") as fh:
        json.dump(data, fh, separators=(",", ":"))
    print(f"{len(rows)} days -> {os.path.relpath(OUT, HERE)}")
    print(f"screen median {data['screenMedian']}, refused {data['screenRefused']}/{len(rows)}")
    print(f"hook   median {data['hookMedian']}, refused {data['hookRefused']}/{len(rows)}")


if __name__ == "__main__":
    main()
