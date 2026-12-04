"""Expand the pool universe: every eligible v4 pool, ranked by fee yield on standing liquidity.

The 256-run sweep had only two volatile pools Canary can use (WBTC/USDC, USDC/cbBTC), because every ETH pool is
excluded -- native ETH is unsupported. So "no volatile winner" was measured on two BTC-correlated pools. If the
venue is broader than that, the candidate set is broader too.

Y0 = fees paid per year / value of the liquidity already standing in the active tick. It is the ceiling on what a
small band can earn there, and it needs no liquidity reconstruction. A static band's unhedged excess is
approximately Y0 * share - divergence, so pools with high Y0 are the ones worth an exact replay.

usage: python3 -I universe.py [days]
"""
import json, urllib.request, time, sys, subprocess

RPCS = ["https://ethereum.publicnode.com", "https://gateway.tenderly.co/public/mainnet",
        "https://eth.drpc.org", "https://rpc.mevblocker.io"]
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"

TOK = {
    "USDC": "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48",
    "USDT": "0xdAC17F958D2ee523a2206206994597C13D831ec7",
    "DAI": "0x6B175474E89094C44Da98b954EedeAC495271d0F",
    "WBTC": "0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599",
    "cbBTC": "0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf",
    "LINK": "0x514910771AF9Ca656af840dff83E8264EcF986CA",
    "UNI": "0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984",
    "AAVE": "0x7Fc66500c84A76Ad7e9c93437bFc5Ac33E2DDaE9",
    "MKR": "0x9f8F72aA9304c8B593d555F12eF6589cC3A579A2",
    "CRV": "0xD533a949740bb3306d119CC777fa900bA034cd52",
    "LDO": "0x5A98FcBEA516Cf06857215779Fd812CA3beF1B32",
    "PEPE": "0x6982508145454Ce325dDbE47a25d4ec3d2311933",
    "SHIB": "0x95aD61b0a150d79219dCF64E1E6Cc01f0B64C4cE",
    "ENA": "0x57e114B691Db790C35207b2e685D4A43181e6061",
    "USDe": "0x4c9EDD5852cd905f086C759E8383e09bff1E68B3",
    "WETH": "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2",
}
DEC = {"USDC": 6, "USDT": 6, "WBTC": 8, "cbBTC": 8}
TIERS = [(100, 1), (500, 10), (3000, 60), (10000, 200)]
PAIRS = [("WBTC", "USDC"), ("cbBTC", "USDC"), ("LINK", "USDC"), ("UNI", "USDC"), ("AAVE", "USDC"),
         ("MKR", "USDC"), ("CRV", "USDC"), ("LDO", "USDC"), ("PEPE", "USDC"), ("SHIB", "USDC"),
         ("ENA", "USDC"), ("WBTC", "USDT"), ("LINK", "USDT"), ("USDC", "USDT"), ("USDC", "DAI")]

_rpc = [0]


def call(method, params, tries=5):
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
            time.sleep(min(5, 1 + k))
    return None


def cast(*a):
    return subprocess.run(["cast", *a], capture_output=True, text=True).stdout.strip()


def poolid(t0, t1, fee, sp):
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
    out = []
    print(f"{'pool':16s} {'fee':>5s} {'swaps/d':>8s} {'$/d fees':>10s} {'Y0 %/yr':>8s} {'avg $':>9s}", flush=True)
    for a, b in PAIRS:
        for fee, sp in TIERS:
            t0, t1 = sorted([a, b], key=lambda s: int(TOK[s], 16))
            d0, d1 = DEC.get(t0, 18), DEC.get(t1, 18)
            P = poolid(a, b, fee, sp)
            fe1 = notional = valsum = 0.0
            n = vn = 0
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
                    price = sq * sq * 10 ** d0 / 10 ** d1
                    if a0 > 0:
                        fe1 += (a0 / 10 ** d0) * fr / 1e6 * price
                        notional += a0 / 10 ** d0 * price
                    elif a1 > 0:
                        fe1 += (a1 / 10 ** d1) * fr / 1e6
                        notional += a1 / 10 ** d1
                    if L > 0:
                        valsum += 2.0 * L * sq / 10 ** d1
                        vn += 1
                    n += 1
                cur = to + 1
            if not ok or n < 20:
                continue
            per_day = fe1 / days
            y0 = per_day / (valsum / vn) * 365 * 100 if vn and valsum else 0.0
            out.append((y0, per_day, a, b, fee, n / days, notional / n))
            print(f"{a + '/' + b:16s} {fee:5d} {n/days:8.0f} {per_day:10,.0f} {y0:8.2f} {notional/n:9,.0f}",
                  flush=True)

    out.sort(reverse=True)
    print("\ntop pools by fee yield on standing liquidity")
    for y0, pd_, a, b, fee, spd, sz in out[:10]:
        print(f"  {y0:6.2f}%/yr  {a}/{b} {fee}  ${pd_:,.0f}/day  {spd:.0f} swaps/day  ${sz:,.0f} avg")
    json.dump(out, open("universe.json", "w"), indent=1)


if __name__ == "__main__":
    main()
