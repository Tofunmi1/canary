#!/usr/bin/env python3
"""Fetch the fixed holdout into a scratch directory. All RPC methods are read-only."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from functools import lru_cache
import gzip
from http.client import HTTPException
import json
import os
from pathlib import Path
import subprocess
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

START = int(datetime(2025, 11, 20, tzinfo=timezone.utc).timestamp())
DAY = 86_400
DAYS = 180
BOUNDARIES = [START + i * DAY for i in range(DAYS + 1)]
MANAGER = "0x360e68faccca8ca495c1b759fd9eee466db9fb32"
STATE = "0x76fd297e2d437cd7f76d50f01afe6160f86e9990"
POOL = "0x20354cf3a44f2980f9fd205b7ed4418fee7ebf82a925c7d3c5d1565eb9831484"
MULTICALL3 = "0xca11bde05977b3631167028862be2a173976ca11"
EVENTS = {
    "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f": ("swap", 6),
    "0xf208f4912782fd25c7f114ca3723a2d5dd6f3bcc3ac8db5af63baa85f711d5ec": ("liquidity", 4),
    "0x29ef05caaff9404b7cb6d1c0e9bbae9eaa7ab2541feba1a9c4248594c08156cb": ("donate", 2),
    "0xe9c42593e71f84403b84352cd168d693e2c9fcd1fdbcc3feb21d92b43e6696f9": ("protocol", 1),
}
ARB_URLS = ("https://arbitrum-one.public.blastapi.io", "https://gateway.tenderly.co/public/arbitrum")
FEEDS = {
    "arbitrum": ("0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3", "0x3f3f5dF88dC9F13eac63DF89EC16ef6e7E25DdE7"),
    "ethereum": ("0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6", "0x3E7d1eAB13ad0104d2750B8863b489D65364e32D"),
}


class RpcError(RuntimeError):
    pass


def rpc_for(label, urls):
    def request(body, many=False):
        payload = json.dumps(body).encode()
        status = "missing result"
        for i in range(4):
            try:
                req = Request(urls[i % len(urls)], payload, {"Content-Type": "application/json", "User-Agent": "Mozilla/5.0"})
                with urlopen(req, timeout=18) as response:
                    data = json.load(response)
                if many and isinstance(data, list) and len(data) == len(body) and all(r.get("result") is not None for r in data):
                    return [r["result"] for r in sorted(data, key=lambda r: r["id"])]
                if not many and data.get("result") is not None:
                    return data["result"]
                if isinstance(data, dict):
                    status = data.get("error", {}).get("code", "missing result")
                else:
                    status = "incomplete batch"
            except HTTPError as err:
                status = err.code
                if len(urls) == 1 and status in (401, 403):
                    break
            except (HTTPException, URLError, TimeoutError, ValueError):
                status = "connection or response error"
            time.sleep(0.3 * (i + 1))
        # A provider error can contain the secret-bearing URL. Report only the method and status.
        method = body[0]["method"] if many else body["method"]
        raise RpcError(f"{label} {method}: {status}")

    def form(method, params, index):
        return {"jsonrpc": "2.0", "method": method, "params": params, "id": index}

    def rpc(method, params):
        return request(form(method, params, 0))

    def batch(calls, size=16):
        def part(rows):
            if len(rows) == 1:
                return [rpc(*rows[0])]
            try:
                return request([form(*row, i) for i, row in enumerate(rows)], many=True)
            except RpcError:
                mid = len(rows) // 2
                return part(rows[:mid]) + part(rows[mid:])

        return [r for group in parallel(part, [calls[i:i + size] for i in range(0, len(calls), size)], workers=4)
                for r in group]

    rpc.batch = batch
    return rpc


def parallel(fn, items, workers=8):
    with ThreadPoolExecutor(max_workers=workers) as pool:
        return list(pool.map(fn, items))


def daily_blocks(rpc, ethereum=False):
    def multicall(n, sig):
        return "eth_call", [{"to": MULTICALL3, "data": selector(sig)}, hex(n)]

    headers = {}

    def load(numbers):
        missing = sorted(set(numbers).difference(headers))
        if ethereum:
            # Ethereum blocks can have large transaction-hash lists. Read only their timestamp.
            data = rpc.batch([multicall(n, "getCurrentBlockTimestamp()") for n in missing])
            headers.update((n, (int(r, 16), None)) for n, r in zip(missing, data))
        else:
            data = rpc.batch([("eth_getBlockByNumber", [hex(n), False]) for n in missing], size=6)
            headers.update((n, (int(r["timestamp"], 16), r["hash"])) for n, r in zip(missing, data))

    def before_all(targets, left, right):
        load([left, right])
        if not headers[left][0] < min(targets) <= max(targets) <= headers[right][0]:
            raise ValueError("chain history does not enclose the requested UTC day")
        todo = {target: (left, right) for target in targets}
        blocks = {}
        step = 0
        while todo:
            probes = {}
            step += 1
            for target, (lo, hi) in list(todo.items()):
                tl, th = headers[lo][0], headers[hi][0]
                # Ethereum post-Merge timestamps are at least 12 seconds apart.
                if hi - lo == 1 or ethereum and target - tl <= 12:
                    blocks[target] = lo
                elif ethereum and th - target < 12:
                    blocks[target] = hi - 1
                else:
                    guess = lo + (hi - lo) * (target - tl) // (th - tl)
                    if step % 4 == 0:
                        guess = (lo + hi) // 2
                    probes[target] = min(hi - 1, max(lo + 1, guess))
                    continue
                del todo[target]
            load(probes.values())
            for target, mid in probes.items():
                lo, hi = todo[target]
                todo[target] = (mid, hi) if headers[mid][0] < target else (lo, mid)
        return [blocks[t] for t in targets]

    if ethereum:
        start, end = 20_000_000, int(rpc("eth_blockNumber", []), 16) - 128
    else:
        start, end = 0, int(rpc("eth_getBlockByNumber", ["finalized", False])["number"], 16)
    a, b = before_all([BOUNDARIES[0], BOUNDARIES[-1]], start, end)
    blocks = [a] + before_all(BOUNDARIES[1:-1], a, b + 1) + [b]
    load(blocks)
    if ethereum:
        hashes = rpc.batch([multicall(n + 1, "getLastBlockHash()") for n in blocks])
        return [[n, headers[n][0], h] for n, h in zip(blocks, hashes)]
    return [[n, *headers[n]] for n in blocks]


def signed(n):
    return n - (1 << 256) if n >> 255 else n


def words(data):
    return [int(data[i:i + 64], 16) for i in range(2, len(data), 64)]


@lru_cache(maxsize=None)
def selector(sig):
    return subprocess.check_output(["cast", "sig", sig], text=True).strip()


def state(rpc, block, sig, *args):
    data = selector(sig) + POOL[2:] + "".join(f"{n % (1 << 256):064x}" for n in args)
    return words(rpc("eth_call", [{"to": STATE, "data": data}, hex(block)]))


def snapshot(rpc, block):
    q, tick, protocol, lp = state(rpc, block, "getSlot0(bytes32)")
    liq, = state(rpc, block, "getLiquidity(bytes32)")
    growth = state(rpc, block, "getFeeGrowthGlobals(bytes32)")
    return [q, signed(tick), liq, protocol, lp, *growth]


def ticks_in_word(rpc, block, word):
    bitmap, = state(rpc, block, "getTickBitmap(bytes32,int16)", word)
    return [word * 256 + i for i in range(256) if (bitmap >> i) & 1]


def logs(rpc, lo, hi):
    def chunk(span):
        a, b = span
        try:
            rows = rpc("eth_getLogs", [{"address": MANAGER, "fromBlock": hex(a), "toBlock": hex(b),
                                       "topics": [list(EVENTS), POOL]}])
            if len(rows) < 10_000:
                return rows
        except RpcError:
            if a == b:
                raise
        if a == b:
            raise RpcError(f"possible truncated logs in block {a}")
        mid = (a + b) // 2
        return chunk((a, mid)) + chunk((mid + 1, b))

    step = 250_000
    out = []
    for batch in parallel(chunk, [(a, min(a + step - 1, hi)) for a in range(lo, hi + 1, step)]):
        for log in batch:
            block, index = int(log["blockNumber"], 16), int(log["logIndex"], 16)
            topic, pool, *_ = log["topics"]
            kind, size = EVENTS[topic]
            data = words(log["data"])
            if log.get("removed") or not lo <= block <= hi or log["address"].lower() != MANAGER or pool != POOL:
                raise ValueError(f"unexpected log at {block}:{index}")
            if len(data) != size:
                raise ValueError(f"unexpected {kind} argument count")
            if kind == "swap":
                data[0], data[1], data[4] = (signed(data[i]) for i in (0, 1, 4))
            elif kind == "liquidity":
                data = [signed(n) for n in data[:3]]
            out.append([block, index, kind, *data])
    out.sort()
    if any(row[:2] == prev[:2] for prev, row in zip(out, out[1:])):
        raise ValueError("duplicate events")
    return out


def pool_history(rpc, blocks):
    lo, hi = blocks[0][0], blocks[-1][0]
    opening, closing, events = parallel(lambda task: task(), [
        lambda: snapshot(rpc, lo), lambda: snapshot(rpc, hi), lambda: logs(rpc, lo + 1, hi),
    ])
    if opening[0] == 0 or opening[4] != 100:
        raise ValueError("opening snapshot is not the fixed 1 bp pool")
    visited = [opening[1], closing[1]] + [e[7] for e in events if e[2] == "swap"]
    touched = range(min(visited) // 256 - 1, max(visited) // 256 + 2)
    ticks = [t for word in parallel(lambda w: ticks_in_word(rpc, lo, w), touched) for t in word]
    tick_info = parallel(lambda t: state(rpc, lo, "getTickLiquidity(bytes32,int24)", t), ticks)
    return {"opening": opening, "closing": closing, "ticks": [[t, g, signed(n)] for t, (g, n) in zip(ticks, tick_info)],
            "events": events, "pool_id": POOL}


def feed_history(rpc, feeds, blocks):
    def call(feed, block, data):
        return "eth_call", [{"to": feed, "data": data}, hex(block)]

    decimals = [words(r)[0] for r in rpc.batch([call(f, blocks[0][0], "0x313ce567") for f in feeds])]
    items = [(b, f, d) for b in blocks for f, d in zip(feeds, decimals)]
    readings = rpc.batch([call(f, b[0], "0xfeaf968c") for b, f, _ in items])  # latestRoundData()

    series = []
    for ((n, ts, _), f, d), read in zip(items, readings):
        rid, px, _, at, answered = words(read)
        if signed(px) <= 0 or rid > answered or not 0 <= ts - at <= 2 * DAY:
            raise ValueError(f"stale or invalid feed {f} at block {n}")
        series.append([px, d, at])

    return [series[i:i + 2] for i in range(0, len(series), 2)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("network", choices=tuple(FEEDS))
    parser.add_argument("scratch", type=Path)
    args = parser.parse_args()
    is_arb = args.network == "arbitrum"
    urls = ARB_URLS if is_arb else (os.environ.get("MAINNET_RPC_URL"),)
    if not all(urls):
        parser.error("set MAINNET_RPC_URL for this invocation only")
    rpc = rpc_for(args.network, urls)
    args.scratch.mkdir(parents=True, exist_ok=True)
    block_cache = args.scratch / f"{args.network}-blocks.json"
    try:
        chain = int(rpc("eth_chainId", []), 16)
        if chain != (42161 if is_arb else 1):
            raise ValueError(f"unexpected chain ID {chain}")
        if block_cache.exists():
            blocks = json.loads(block_cache.read_text())
        else:
            blocks = daily_blocks(rpc, ethereum=not is_arb)
            block_cache.write_text(json.dumps(blocks))
        print(f"{args.network}: 181 UTC boundaries resolved", flush=True)
        if is_arb:
            history, marks = parallel(lambda task: task(), [lambda: pool_history(rpc, blocks),
                                                             lambda: feed_history(rpc, FEEDS[args.network], blocks)])
        else:
            history, marks = {}, feed_history(rpc, FEEDS[args.network], blocks)
    except (RpcError, ValueError) as err:
        parser.exit(1, f"{err}\n")
    target = args.scratch / f"{args.network}.json.gz"
    with gzip.open(target, "wt") as fout:
        json.dump(dict(history, chain=chain, blocks=blocks, marks=marks, boundaries=BOUNDARIES), fout, separators=(",", ":"))
    print(f"{args.network}: saved {target}")


if __name__ == "__main__":
    main()
