#!/usr/bin/env python3
"""The fee budget of every pegged v4 pool, in one numeraire, with the margin that decides whether it can pay.

`budget.py` reports each pool's fee revenue in whatever token1 happens to be: dollars for USDC pairs, ETH for
wETH pairs, BTC for the bitcoin wrappers. Ranking those rows against each other mixes units. This file fixes that,
and then does the thing `budget.py` cannot: it computes the participation margin `s = sigma / sigma_c` for each pool
from the same swap stream, so the answer is not "how many fees" but "do the fees cover the loss".

    sigma_c^2 = 4 * (fees per second) / (sqrt(q) * L)      Belokon & Berezovskiy, eq (34)
    s = sigma / sigma_c

s < 1: fees cover the loss at every width, a band can pay. s > 1: no width pays.

All three inputs are read from the chain, nothing is fitted:
  fees    Swap logs: the input side times the fee rate that event itself carries
  L       the pool's active liquidity, PoolManager.extsload(pools[6] + 3)
  sigma   realised variance of the pool's own price, sum(r^2/dt) over consecutive swaps, annualised

usage: python3 -I budget_usd.py [days]
"""
import json, math, subprocess, sys, urllib.request
from concurrent.futures import ThreadPoolExecutor

RPCS = ["https://ethereum.publicnode.com", "https://gateway.tenderly.co/public/mainnet",
        "https://eth.drpc.org", "https://rpc.mevblocker.io"]
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"

# poolId, token0, token1, fee pips, decimals0, decimals1, usd per token1
POOLS = [
    ("0xe018f09af38956affdfeab72c2cefbcd4e6fee44d09df7525ec9dba3e51356a5", "USDC", "USDT", 100, 6, 6, 1.0),
    ("0x1d5b2949ece8754c2d736991c62c5162bd144f497b2212182401b9bae77e2d76", "wstETH", "ETH", 100, 18, 18, None),
    ("0x2f92b371aef58f0abe9c10c06423de083405991f2839638914a1031e91d9a723", "WBTC", "cbBTC", 100, 8, 8, None),
    ("0xe8cd99d03f69ff1b14b27c1974d2665693d2d8cf3f4b0e3f9133241e02c00d23", "rETH", "ETH", 500, 18, 18, None),
    ("0xe541b44249066366e0edc2f6b71f431169e5747a50cbc3506e85203079af215a", "ETH", "WETH", 500, 18, 18, None),
    ("0xd967702f17f83d907b36e66c9a62eb50ac327432c581d5b273a76519692434be", "USDC", "DAI", 100, 6, 18, 1.0),
]
USD1 = {"USDT": 1.0, "ETH": None, "cbBTC": None, "WETH": None, "DAI": 1.0}

_rpc = [0]
SECONDS_PER_YEAR = 31_536_000


def call(method, params, tries=6):
    for k in range(tries):
        u = RPCS[(_rpc[0] + k) % len(RPCS)]
        try:
            req = urllib.request.Request(
                u, data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                headers={"content-type": "application/json", "user-agent": "Mozilla/5.0"})
            r = json.load(urllib.request.urlopen(req, timeout=60))
            if "result" in r:
                _rpc[0] = (_rpc[0] + k) % len(RPCS)
                return r["result"]
        except Exception:
            continue
    return None


def spot_prices():
    """usd per ETH and per BTC. one public quote, used only to put three numericaires on one scale"""
    for _ in range(3):
        try:
            u = ("https://api.coingecko.com/api/v3/simple/price?ids=ethereum,bitcoin&vs_currencies=usd")
            r = json.load(urllib.request.urlopen(u, timeout=30))
            return r["ethereum"]["usd"], r["bitcoin"]["usd"]
        except Exception:
            pass
    raise SystemExit("no usd quote: rerun, or pass prices by hand")


def i256(word):
    """a 32 byte word holding a sign extended int128. the sign lives in the top bit of the whole word, and
    masking to 128 bits first turns every negative amount into a huge positive one: that bug made the first
    run of this file report $1e23 of fees per year."""
    v = int(word, 16)
    return v - (1 << 256) if v >> 255 else v


def extsload(pool_id, offset):
    """active liquidity: pools[6] is the Pool.State struct, liquidity sits at +3"""
    word = pool_id[2:].lower() + ("%064x" % 6)
    slot = subprocess.run(["cast", "keccak", "0x" + word], capture_output=True, text=True).stdout.strip()
    slot = "0x%064x" % ((int(slot, 16) + offset) % (1 << 256))
    for k in range(4):
        r = subprocess.run(["cast", "call", "--rpc-url", RPCS[k % len(RPCS)], PM,
                            "extsload(bytes32)(bytes32)", slot], capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            return int(r.stdout.strip(), 0) & ((1 << 128) - 1)
    return 0


def run(pool):
    pid, a, b, fee, d0, d1, usd1 = pool
    head = int(call("eth_blockNumber", []), 16)
    days = NDAYS
    lo = head - (days * 7200)
    tot = 0.0          # fees, token1 raw units
    swaps = []
    cur = lo
    while cur <= head:
        to = min(cur + 9999, head)
        r = call("eth_getLogs", [{"address": PM, "fromBlock": hex(cur), "toBlock": hex(to),
                                  "topics": [SWAP, pid]}])
        if r is None:
            return None
        for lg in r:
            dd = lg["data"][2:]
            w = [dd[i * 64:(i + 1) * 64] for i in range(len(dd) // 64)]
            a0 = i256(w[0])
            a1 = i256(w[1])
            sq = int(w[2], 16) / 2.0 ** 96
            fr = int(w[5], 16) & 0xFFFFFF
            fr = fr if 0 < fr < 1_000_000 else fee
            # the swapper's input side is positive in the pool's delta. fees are the fee rate of that input,
            # expressed in token1 so every pool can be added up
            if a0 > 0:
                tot += a0 * fr / 1e6 * (sq * sq)
            elif a1 > 0:
                tot += a1 * fr / 1e6
            swaps.append((int(lg["blockNumber"], 16), sq * sq))
        cur = to + 1

    if not swaps:
        return None
    swaps.sort()
    # realised variance from 15 minute bars, not from swap to swap: consecutive swaps in one block have dt = 0 and
    # the microstructure noise between them is not a price move. a bar keeps the last trade in it.
    BAR = 900
    first_block, first_t = swaps[0][0], swaps[0][0] * 12  # block time is only used to space the bars
    bars = {}
    for blk, p_ in swaps:
        bars[(blk * 12 - first_t) // BAR] = p_
    keys = sorted(bars)
    s2, n = 0.0, 0
    for i in range(1, len(keys)):
        a_, b_ = bars[keys[i - 1]], bars[keys[i]]
        if a_ <= 0 or b_ <= 0:
            continue
        r = math.log(b_ / a_)
        s2 += r * r
        n += 1
    sig2 = s2 / max(n, 1) / BAR                 # per second
    sigma = math.sqrt(sig2 * SECONDS_PER_YEAR)

    # fees per second, in token1 raw units, and the active liquidity
    fees_per_s = tot / (days * 86400)
    L = extsload(pid, 3)
    sqrtq = swaps[-1][1] ** 0.5                 # token1 per token0, sqrt
    sigc2 = 4 * fees_per_s / (sqrtq * L) if L else 0.0
    s = math.sqrt(sig2 / sigc2) if sigc2 > 0 else float("inf")

    usd = usd1 if usd1 is not None else (ETH_USD if b in ("ETH", "WETH") else BTC_USD)
    fees_usd_yr = fees_per_s / 10 ** d1 * usd * SECONDS_PER_YEAR
    return {
        "pool": f"{a}/{b} {fee}", "fees_usd_yr": fees_usd_yr, "sigma": sigma,
        "sigma_c": math.sqrt(sigc2 * SECONDS_PER_YEAR) if sigc2 else float("inf"),
        "s": s, "L": L, "swaps": len(swaps),
    }


def main():
    global NDAYS, ETH_USD, BTC_USD
    NDAYS = int(sys.argv[1]) if len(sys.argv) > 1 else 7
    ETH_USD, BTC_USD = spot_prices()
    print(f"{NDAYS} days, ETH ${ETH_USD:,.0f}, BTC ${BTC_USD:,.0f} (coingecko)")
    with ThreadPoolExecutor(max_workers=4) as p:
        rows = [r for r in p.map(run, POOLS) if r]
    rows.sort(key=lambda r: -r["fees_usd_yr"])
    print(f"\n{'pool':>16s}{'fees $/yr':>12s}{'APR@1M':>9s}{'sigma%':>9s}{'sigma_c%':>10s}{'s':>7s}{'swaps':>7s}")
    for r in rows:
        print(f"{r['pool']:>16s}{r['fees_usd_yr']:12,.0f}{100 * r['fees_usd_yr'] / 1e6:8.2f}%"
              f"{100 * r['sigma']:9.1f}{100 * r['sigma_c']:10.1f}{r['s']:7.2f}{r['swaps']:7d}")
    print("\nceiling APR = every fee in the pool captured on $1M. s < 1 is where a band can pay.")
    json.dump(rows, open("budget_usd.json", "w"), indent=1)


if __name__ == "__main__":
    main()
