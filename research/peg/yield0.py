"""Which pools pay enough per unit of competing liquidity to make a small band worth it?

The finding that makes this the right question: a band at size s (its liquidity over the pool's) earns

    fee APR = Y0 / (1 + s),      Y0 = the pool's fee yield on the liquidity already in the range

so a band is *best when small* and its ceiling is Y0. Excess over a full-range twin is then Y0/(1+s) - D, where D is
divergence, which does not shrink with size. The 256-run sweep tested every strategy at s corresponding to $1M, which
is the *worst* point on that curve. So the sweep understates every strategy at small size, and the pools worth
re-testing are the ones with a high Y0.

Y0 is measurable from Swap logs alone: fees paid per day, divided by the value of the active liquidity. No liquidity
reconstruction needed. This screens candidates before spending 45 minutes on an exact replay.

usage: python3 -I yield0.py [days]
"""
import json, urllib.request, time, sys, subprocess

RPCS = ["https://ethereum.publicnode.com", "https://gateway.tenderly.co/public/mainnet",
        "https://eth.drpc.org", "https://rpc.mevblocker.io"]
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"

TOK = {
    "WETH": "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2",
    "USDC": "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48",
    "USDT": "0xdAC17F958D2ee523a2206206994597C13D831ec7",
    "WBTC": "0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599",
    "cbBTC": "0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf",
    "DAI": "0x6B175474E89094C44Da98b954EedeAC495271d0F",
}
DEC = {"USDC": 6, "USDT": 6, "DAI": 18, "WBTC": 8, "cbBTC": 8, "WETH": 18}

# eligible only: no native ETH, so no ETH/xxx pool. pairs a curator could actually use.
CAND = [("WBTC", "USDC"), ("cbBTC", "USDC"), ("WBTC", "cbBTC"), ("USDC", "USDT")]
TIERS = [(500, 10), (3000, 60)]

_rpc = [0]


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
            time.sleep(min(6, 1 + k))
    return None


def cast(*a):
    return subprocess.run(["cast", *a], capture_output=True, text=True).stdout.strip()


def pid(t0, t1, fee, sp):
    x, y = sorted([TOK[t0], TOK[t1]], key=lambda s: int(s, 16))
    enc = cast("abi-encode", "f(address,address,uint24,int24,address)", x, y, str(fee), str(sp),
               "0x0000000000000000000000000000000000000000")
    return cast("keccak", enc)


def sgn(v):
    v &= (1 << 128) - 1
    return v - (1 << 128) if v >= (1 << 127) else v


def main():
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 7
    head = int(call("eth_blockNumber", []), 16)
    span = days * 7200
    print(f"{'pool':18s} {'fee':>5s} {'$/day fees':>11s} {'Y0 %/yr':>8s} {'swaps/day':>10s} {'avg $':>8s}")

    for a, b, fee, sp in [(p[0], p[1], f, s) for p in CAND for f, s in TIERS]:
        t0, t1 = sorted([a, b], key=lambda s: int(TOK[s], 16))
        d0, d1 = DEC[t0], DEC[t1]
        P = pid(a, b, fee, sp)
        tot_fee1 = 0.0     # fees in token1, human units
        notional = 0.0
        n = 0
        valsum = 0.0       # sum of the value of active liquidity, human token1
        vn = 0
        cur = head - span
        ok = True
        while cur <= head:
            to = min(cur + 9999, head)
            r = call("eth_getLogs", [{"address": PM, "fromBlock": hex(cur), "toBlock": hex(to),
                                      "topics": [SWAP, P]}])
            if r is None:
                ok = False
                break
            for lg in r:
                dd = lg["data"][2:]
                w = [dd[i * 64:(i + 1) * 64] for i in range(len(dd) // 64)]
                a0 = sgn(int(w[0], 16) & ((1 << 128) - 1))
                a1 = sgn(int(w[1], 16) & ((1 << 128) - 1))
                sq = int(w[2], 16) / 2.0 ** 96
                L = int(w[3], 16)
                fr = int(w[-1][-6:], 16)
                fr = fr if 0 < fr < 1_000_000 else fee
                price = sq * sq * 10 ** d0 / 10 ** d1   # token1 per token0, human units
                if a0 > 0:
                    tot_fee1 += (a0 / 10 ** d0) * fr / 1e6 * price
                    notional += a0 / 10 ** d0 * price
                elif a1 > 0:
                    tot_fee1 += (a1 / 10 ** d1) * fr / 1e6
                    notional += a1 / 10 ** d1
                if L > 0:
                    # value of the liquidity standing in the active tick, in human token1: ~2 * L * sqrtP
                    valsum += 2.0 * L * sq / 10 ** d1
                    vn += 1
                n += 1
            cur = to + 1
        if not ok or n == 0:
            print(f"{a + '/' + b:18s} {fee:5d}   (no swaps / fetch failed)")
            continue
        per_day = tot_fee1 / days
        actval = valsum / vn if vn else 0.0
        y0 = per_day / actval * 365 * 100 if actval > 0 else 0.0
        print(f"{a + '/' + b:18s} {fee:5d} {per_day:11,.0f} {y0:8.2f} {n/days:10.0f} {notional/max(n,1):8,.0f}")


if __name__ == "__main__":
    main()
