#!/usr/bin/env python3
"""turn a fetched day into what the solidity replay reads: starting positions, flat event arrays, and the real
numbers to compare against"""
import json, sys, hashlib
from math import isqrt
from pathlib import Path

RAW = Path(__file__).resolve().parent / "raw"
Q = 1 << 256


def seed_positions(d):
    """rebuild liquidity so that every later burn has a position to come out of.
    1) for each (lo,hi) the day touches, the most it ever goes below where it started must be there at the start
    2) whatever is left of the real tick liquidity is laid down as one slab per gap between ticks"""
    running, need = {}, {}
    for e in d["events"]:
        if e["k"] == 1:
            key = (e["lo"], e["hi"])
            running[key] = running.get(key, 0) + e["dL"]
            need[key] = max(need.get(key, 0), -running[key])
    net = {t["tick"]: t["net"] for t in d["before"]["ticks"]}
    own = []
    for (lo, hi), L in need.items():
        if L:
            own.append((lo, hi, L))
            net[lo] = net.get(lo, 0) - L
            net[hi] = net.get(hi, 0) + L
    ticks, slabs, run = sorted(net), [], 0
    for i, t in enumerate(ticks):
        run += net[t]
        if run < 0:
            raise SystemExit(f"starting liquidity goes negative at tick {t}: the data is inconsistent")
        if run and i + 1 < len(ticks):
            slabs.append((t, ticks[i + 1], run))
    if run:
        raise SystemExit("tick liquidity does not sum to zero")
    return own, slabs


def always_there(d):
    """ticks that stay initialised all day. only their fee records can be compared start to end"""
    gross = {t["tick"]: t["gross"] for t in d["before"]["ticks"]}
    ok = {t for t, g in gross.items() if g > 0}
    for e in d["events"]:
        if e["k"] == 1:
            for t in (e["lo"], e["hi"]):
                gross[t] = gross.get(t, 0) + e["dL"]
                if gross[t] == 0:
                    ok.discard(t)
    return ok


def pick_ranges(d, ok):
    """3 around the starting price by distance, 3 spanned by the ticks real LPs use most"""
    now, gross = d["before"]["tick"], {t["tick"]: t["gross"] for t in d["before"]["ticks"]}
    below, above = sorted((t for t in ok if t <= now), reverse=True), sorted(t for t in ok if t > now)
    out = []
    for half in (50, 500, 2000):
        lo = next(t for t in below if now - t >= half)
        hi = next(t for t in above if t - now >= half)
        out.append((lo, hi))
    heavy_lo = sorted((t for t in below if now - t <= 5000), key=lambda t: -gross[t])
    heavy_hi = sorted((t for t in above if t - now <= 5000), key=lambda t: -gross[t])
    for pair in zip(heavy_lo, heavy_hi):
        if len(out) == 6:
            break
        if pair not in out:
            out.append(pair)
    return out


def inside(state, lo, hi, which):
    ticks = {t["tick"]: t for t in state["ticks"]}
    g = state[f"growth{which}"]
    lo_out, hi_out = ticks[lo][f"out{which}"], ticks[hi][f"out{which}"]
    below = lo_out if state["tick"] >= lo else g - lo_out
    above = hi_out if state["tick"] < hi else g - hi_out
    return (g - below - above) % Q


def prepare(name):
    src = RAW / f"{name}.json"
    d = json.loads(src.read_text())
    own, slabs = seed_positions(d)
    ranges = pick_ranges(d, always_there(d))
    ev = d["events"]
    if any(e["k"] == 3 for e in ev):
        raise SystemExit("the protocol fee changed during the day: not handled")
    col = {k: [] for k in ("kind", "block", "lo", "hi", "dL", "zeroForOne", "amountIn", "amountOut", "price", "liq", "tick", "paid0", "paid1")}
    for e in ev:
        k = e["k"]
        z = k == 0 and e["a0"] > 0
        col["kind"].append(k)
        col["block"].append(e["b"])
        col["lo"].append(e.get("lo", 0))
        col["hi"].append(e.get("hi", 0))
        col["dL"].append(str(e.get("dL", 0)))
        col["zeroForOne"].append(1 if z else 0)
        col["amountIn"].append(str(max(e.get("a0", 0), e.get("a1", 0), 0)))
        col["amountOut"].append(str(max(-e.get("a0", 0), -e.get("a1", 0), 0)))
        col["price"].append(str(e.get("p", 0)))
        col["liq"].append(str(e.get("L", 0)))
        col["tick"].append(e.get("t", 0))
        col["paid0"].append(str(e.get("paid0", 0)))
        col["paid1"].append(str(e.get("paid1", 0)))
    real = {
        "range_lo": [r[0] for r in ranges], "range_hi": [r[1] for r in ranges],
        "inside0": [str((inside(d["after"], *r, 0) - inside(d["before"], *r, 0)) % Q) for r in ranges],
        "inside1": [str((inside(d["after"], *r, 1) - inside(d["before"], *r, 1)) % Q) for r in ranges],
        "global0": str((d["after"]["growth0"] - d["before"]["growth0"]) % Q),
        "global1": str((d["after"]["growth1"] - d["before"]["growth1"]) % Q),
        "endPrice": str(d["after"]["sqrtP"]),
    }
    n = d["before"]["feeProtocol"]
    if n % 16 != n >> 4:
        raise SystemExit("the protocol takes a different share per token that day: the lab copy doesnt handle that")
    out = {
        "startPrice": str(d["before"]["sqrtP"]), "startTick": d["before"]["tick"], "startLiquidity": str(d["before"]["liquidity"]),
        "protocolDiv0": n % 16, "protocolDiv1": n >> 4,
        "seed_lo": [p[0] for p in own + slabs], "seed_hi": [p[1] for p in own + slabs],
        "seed_L": [str(p[2]) for p in own + slabs], "seed_own": len(own),
        **col, **real,
    }
    (RAW / f"{name}.replay.json").write_text(json.dumps(out))
    (RAW / f"{name}.lab.json").write_text(json.dumps(flipped(d, out)))
    return {"day": name, "events": len(ev), "seeded": len(own) + len(slabs),
            "sha256": hashlib.sha256(src.read_bytes()).hexdigest()}


# the lab's copy of the same pool with the tokens the other way round: token0 = WETH (the thing that moves),
# token1 = USDC (dollars). same pool, same maths, prices upside down. strategies read naturally and values are dollars
Q192 = 1 << 192


def flipped(d, out):
    price = lambda p: str(Q192 // int(p)) if int(p) else "0"
    f = {
        "startPrice": price(out["startPrice"]),
        "seed_lo": [-h for h in out["seed_hi"]], "seed_hi": [-l for l in out["seed_lo"]], "seed_L": out["seed_L"],
        "seed_own": out["seed_own"], "kind": out["kind"], "block": out["block"],
        "lo": [-h for h in out["hi"]], "hi": [-l for l in out["lo"]], "dL": out["dL"],
        "zeroForOne": [0 if (k == 0 and z) else (1 if k == 0 else 0) for k, z in zip(out["kind"], out["zeroForOne"])],
        "amountIn": out["amountIn"], "price": [price(p) for p in out["price"]],
        # the protocol takes 1/n of every fee (0 = none). it has not always been on, so each day says
        "protocolDiv": out["protocolDiv0"],
        "paid0": out["paid1"], "paid1": out["paid0"], "endPrice": price(out["endPrice"]),
        "firstBlock": d["start"], "lastBlock": d["end"], "timestamp": d["timestamp"],
        # chainlink ETH/USD as raw USDC per raw WETH (taking 1 USDC = 1 dollar)
        "oracleBlock": [o["b"] for o in d["oracle"]],
        "oraclePrice": [str(isqrt(round(o["price"] * 1e8) * Q192 // 10 ** 20)) for o in d["oracle"]],
        "baseFeeWei": [str(round(g * 1e9)) for g in d["baseFeeGwei"]],
    }
    f["range_lo"] = [-h for h in out["range_hi"]]
    f["range_hi"] = [-l for l in out["range_lo"]]
    f["inside0"], f["inside1"] = out["inside1"], out["inside0"]  # what real LPs earned there over the day
    for name, i in (("weth", 0), ("usdc", 1)):
        a = d["aave"][name]
        f[f"aave{i}"] = [round(a["borrowApr"] * 1e4), round(a["supplyApr"] * 1e4), a["ltvBps"], a["liqThresholdBps"], a["liqBonusBps"]]
    return f


if __name__ == "__main__":
    names = sys.argv[1:] or sorted(p.stem for p in RAW.glob("*.json") if p.name.count(".") == 1)
    for n in names:
        print(json.dumps(prepare(n)))
