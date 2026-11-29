#!/usr/bin/env python3
"""download real history of the uniswap v3 USDC/WETH 0.05% pool for replay.

    MAINNET_RPC_URL=... python3 test/lab/data/fetch.py            # the 8 fixed days
    python3 test/lab/data/fetch.py --days 0 --blocks 600           # a short one

the days are fixed by rule (one every 14 days back from block 26,500,000), picked before looking at any of them.
the 4 oldest are for tuning, the 4 newest are held out
"""
import argparse, json, random, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import rpc

POOL = "0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640"
SPACING = 10
ANCHOR, EVERY, DAY = 26_500_000, 100_800, 7_200
MULTICALL = "0xca11bde05977b3631167028862be2a173976ca11"
CHAINLINK = "0x5f4ec3df9cbd43714fe2740f5e3616155c5b8419"  # ETH/USD proxy
AAVE = "0x87870bca3f3fd6335c3f4ce8392d69350b4fa4e2"
USDC = "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"
WETH = "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2"
TOPIC = {
    "swap": "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67",
    "mint": "0x7a53080ba414158be7ec69b987b5fb7d07dee101fe85488f0853ae16239d0bde",
    "burn": "0x0c396cd989a39f4459b5fa1aed6a9a8dcdbc45908acfd67e028cd568da98982c",
    "flash": "0xbdbdb71d7860376ba52b25a5028beea23581364a40522f6bcfb86bb1f2dca633",
    "setfee": "0x973d8d92bb299f4af6ce49b52a8adb85ae46b9f214c4c4fc06ac77401237b133",
}
ANSWER = "0x0559884fd3a460db3073b7fc896cc77986f16e378210ded43186175bf646fc5f"
OUT = Path(__file__).resolve().parent / "raw"


def word(x):
    return format(x % (1 << 256), "064x")


def uint(h, i):
    return int(h[i * 64:(i + 1) * 64], 16)


def sint(h, i):
    v = uint(h, i)
    return v - (1 << 256) if v >> 255 else v


def multicall(calls, block, chunk=400):
    """calls: [(target, calldata hex without 0x)] -> [return hex]"""
    out = []
    for at in range(0, len(calls), chunk):
        part = calls[at:at + chunk]
        tuples = []
        for to, data in part:
            raw = len(data) // 2
            tuples.append(word(int(to, 16)) + word(0) + word(0x60) + word(raw) + data + "0" * ((64 - len(data) % 64) % 64))
        offs, pos = [], 32 * len(part)
        for t in tuples:
            offs.append(word(pos))
            pos += len(t) // 2
        payload = "0x82ad56cb" + word(0x20) + word(len(part)) + "".join(offs) + "".join(tuples)
        h = rpc.call("eth_call", [{"to": MULTICALL, "data": payload}, hex(block)])[2:]
        n = uint(h, 1)
        base = 2 * 64
        for i in range(n):
            start = base + uint(h, 2 + i) * 2
            t = h[start:]
            if uint(t, 0) != 1:
                raise rpc.RpcError("a call inside multicall failed")
            blen = int(t[128:192], 16)
            out.append(t[192:192 + blen * 2])
    return out


def pool_state(block, want_ticks=None):
    s = multicall([(POOL, "3850c7bd"), (POOL, "1a686502"), (POOL, "f3058399"), (POOL, "46141319")], block)
    st = {"sqrtP": uint(s[0], 0), "tick": sint(s[0], 1), "feeProtocol": uint(s[0], 5), "liquidity": uint(s[1], 0),
          "growth0": uint(s[2], 0), "growth1": uint(s[3], 0)}
    if want_ticks is None:
        lo_word, hi_word = (-887272 // SPACING) >> 8, (887272 // SPACING) >> 8
        words = list(range(lo_word, hi_word + 1))
        maps = multicall([(POOL, "5339c296" + word(w)) for w in words], block, chunk=800)
        want_ticks = []
        for w, m in zip(words, maps):
            bits = uint(m, 0)
            while bits:
                b = (bits & -bits).bit_length() - 1
                want_ticks.append((w * 256 + b) * SPACING)
                bits &= bits - 1
    got = multicall([(POOL, "f30dba93" + word(t)) for t in want_ticks], block, chunk=300)
    st["ticks"] = [{"tick": t, "gross": uint(g, 0), "net": sint(g, 1), "out0": uint(g, 2), "out1": uint(g, 3),
                    "init": uint(g, 7)} for t, g in zip(want_ticks, got)]
    return st


def logs(address, topics, a, b, url=rpc.LOGS_URL, step=2000):
    out = []
    for at in range(a, b + 1, step):
        out += rpc.call("eth_getLogs", [{"address": address, "topics": [topics], "fromBlock": hex(at),
                                         "toBlock": hex(min(b, at + step - 1))}], url=url)
    return out


def cross_check(got, a, b, samples=12):
    """the public endpoint against yours, on random 10 block windows"""
    rng = random.Random(a)
    key = lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16), l["data"], tuple(l["topics"]))
    seen = 0
    for _ in range(samples):
        s = rng.randrange(a, b - 9)
        mine = logs(POOL, list(TOPIC.values()), s, s + 9, url=rpc.URL, step=10)
        theirs = [l for l in got if s <= int(l["blockNumber"], 16) <= s + 9]
        if sorted(map(key, mine)) != sorted(map(key, theirs)):
            raise SystemExit(f"log sources disagree in blocks {s}..{s + 9}")
        seen += len(mine)
    return {"windows": samples, "logs_compared": seen}


def events_of(raw):
    ev = []
    names = {v: k for k, v in TOPIC.items()}
    for l in sorted(raw, key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16))):
        kind, d, block = names[l["topics"][0]], l["data"][2:], int(l["blockNumber"], 16)
        if kind == "swap":
            ev.append({"b": block, "k": 0, "a0": sint(d, 0), "a1": sint(d, 1), "p": uint(d, 2), "L": uint(d, 3), "t": sint(d, 4)})
        elif kind in ("mint", "burn"):
            lo, hi = (sint(l["topics"][i][2:], 0) for i in (2, 3))
            amount = uint(d, 1) if kind == "mint" else uint(d, 0)
            if amount:
                ev.append({"b": block, "k": 1, "lo": lo, "hi": hi, "dL": amount if kind == "mint" else -amount})
        elif kind == "flash":
            ev.append({"b": block, "k": 2, "paid0": uint(d, 2), "paid1": uint(d, 3)})
        else:
            ev.append({"b": block, "k": 3})
    return ev


def aave(block):
    out = {}
    for name, token, dec in (("usdc", USDC, 6), ("weth", WETH, 18)):
        r = multicall([(AAVE, "35ea6a75" + word(int(token, 16)))], block)[0]  # getReserveData
        cfg, atoken = uint(r, 0), "0x" + r[8 * 64 + 24:9 * 64]
        free = uint(multicall([(token, "70a08231" + word(int(atoken, 16)))], block)[0], 0)
        out[name] = {"supplyApr": uint(r, 2) / 1e27, "borrowApr": uint(r, 4) / 1e27,
                     "ltvBps": cfg & 0xffff, "liqThresholdBps": (cfg >> 16) & 0xffff,
                     "liqBonusBps": ((cfg >> 32) & 0xffff) - 10_000, "free": free / 10 ** dec}
    return out


def day(i, blocks):
    start = ANCHOR - i * EVERY - DAY
    end = start + blocks - 1
    name = f"day{i}" if blocks == DAY else f"day{i}_{blocks}"
    path = OUT / f"{name}.json"
    if path.exists():
        print(name, "already there")
        return
    print(name, "blocks", start, "..", end, flush=True)
    before = pool_state(start - 1)
    raw = logs(POOL, list(TOPIC.values()), start, end)
    check = cross_check(raw, start, end)
    ev = events_of(raw)
    touched = sorted({t["tick"] for t in before["ticks"]})
    after = pool_state(end, want_ticks=sorted(set(touched) | {e[k] for e in ev if e["k"] == 1 for k in ("lo", "hi")}))
    agg = "0x" + multicall([(CHAINLINK, "245a7bfc")], start)[0][24:]
    lead = 600  # so the oracle has a value from the first block
    answers = logs(agg, ANSWER, start - lead, end)
    oracle = [{"b": int(l["blockNumber"], 16), "price": sint(l["topics"][1][2:], 0) / 1e8} for l in answers]
    first = multicall([(CHAINLINK, "50d25bcd")], start - 1)[0]  # latestAnswer
    oracle.insert(0, {"b": start - 1, "price": sint(first, 0) / 1e8})
    fees = [int(rpc.call("eth_getBlockByNumber", [hex(b), False])["baseFeePerGas"], 16) / 1e9
            for b in range(start, end + 1, max(1, blocks // 24))]
    stamp = int(rpc.call("eth_getBlockByNumber", [hex(start), False])["timestamp"], 16)
    OUT.mkdir(exist_ok=True)
    path.write_text(json.dumps({"pool": POOL, "start": start, "end": end, "timestamp": stamp, "before": before,
                                "after": after, "events": ev, "oracle": oracle, "baseFeeGwei": fees,
                                "aave": aave(start), "logCheck": check}))
    kinds = [sum(e["k"] == k for e in ev) for k in range(4)]
    print(f"  {name}: swaps {kinds[0]}, mint/burn {kinds[1]}, flash {kinds[2]}, fee changes {kinds[3]}, "
          f"ticks {len(before['ticks'])}, oracle updates {len(oracle)}, "
          f"cross check {check['logs_compared']} logs equal, feeProtocol {before['feeProtocol']}", flush=True)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--days", default="0,1,2,3,4,5,6,7")
    ap.add_argument("--blocks", type=int, default=DAY)
    a = ap.parse_args()
    for i in a.days.split(","):
        day(int(i), a.blocks)
