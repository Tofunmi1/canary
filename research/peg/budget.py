"""Where can a fee-share band ever win? Screen pools by their fee budget.

The one unhedged winner is a static band on a pegged pool, and its return is bounded by the pool's fee revenue divided
by the capital deployed (see RESULTS.md): the band can take most of a pool's fees, but not more. So the question
"which pools are worth a band" has a one-number answer that can be measured before anyone deploys:

    fee revenue per year  /  capital you would deploy

That is the ceiling on the band's excess, since the full-range twin earns almost nothing. A pool whose whole fee stream
is $25/yr cannot pay a $1M sleeve anything, no matter how clever the width. This screens for that.

Fee revenue is read from the Swap events themselves: the event carries the fee rate, and the positive amount is what
the swapper paid in, so fees = input * fee / 1e6, converted to token1 at that swap's own price.

usage: python3 -I budget.py [days] [capital_usd]
"""
import json, urllib.request, time, sys

RPCS = ["https://ethereum.publicnode.com", "https://gateway.tenderly.co/public/mainnet",
        "https://eth.drpc.org", "https://rpc.mevblocker.io"]
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"

ADDR = {
    "ETH": "0x0000000000000000000000000000000000000000",
    "WETH": "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2",
    "USDC": "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48",
    "USDT": "0xdAC17F958D2ee523a2206206994597C13D831ec7",
    "DAI": "0x6B175474E89094C44Da98b954EedeAC495271d0F",
    "USDS": "0xdC035D45d973E3EC169d2276DDab16f1e407384F",
    "crvUSD": "0xf939E0A03FB07F59A73314E73794Be0E57ac1b4E",
    "USDe": "0x4c9EDD5852cd905f086C759E8383e09bff1E68B3",
    "sUSDe": "0x9D39A5DE30e57443BfF2A8307A4256c8797A3497",
    "sDAI": "0x83F20F44975D03b1b09e64809B757c47f942BEeA",
    "WBTC": "0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599",
    "cbBTC": "0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf",
    "wstETH": "0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0",
    "stETH": "0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84",
    "rETH": "0xae78736Cd615f374D3085123A210448E74Fc6393",
    "cbETH": "0xBe9895146f7AF43049ca1c1AE358B0541Ea49704",
    "weETH": "0xCd5fE23C85820F7B72D0926FC9b05b43E359b7ee",
}
DEC = {"USDC": 6, "USDT": 6, "WBTC": 8, "cbBTC": 8}
BY_ADDR = {v.lower(): k for k, v in ADDR.items()}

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


def sgn(v, bits=128):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >= (1 << (bits - 1)) else v


def main():
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 7
    cap = float(sys.argv[2]) if len(sys.argv) > 2 else 1e6
    head = int(call("eth_blockNumber", []), 16)
    span = days * 7200
    pools = json.load(open("pools_peg.json"))

    rows = []
    for n, a, b, fee, sp, pid in pools:
        # token0 is the lower address
        t0, t1 = sorted([a, b], key=lambda s: int(ADDR[s], 16))
        d1 = DEC.get(t1, 18)
        d0 = DEC.get(t0, 18)
        lo = head - span
        tot = 0.0
        nsw = 0
        notional = 0.0
        cur = lo
        bad = False
        while cur <= head:
            to = min(cur + 9999, head)
            r = call("eth_getLogs", [{"address": PM, "fromBlock": hex(cur), "toBlock": hex(to),
                                      "topics": [SWAP, pid]}])
            if r is None:
                bad = True
                break
            for lg in r:
                dd = lg["data"][2:]
                w = [dd[i * 64:(i + 1) * 64] for i in range(len(dd) // 64)]
                a0 = sgn(int(w[0], 16) & ((1 << 128) - 1))
                a1 = sgn(int(w[1], 16) & ((1 << 128) - 1))
                sq = int(w[2], 16) / 2.0 ** 96
                fr = int(w[-1][-6:], 16) if len(w[-1]) >= 6 else fee
                fr = fr if 0 < fr < 1_000_000 else fee
                price = sq * sq          # token1 per token0
                if a0 > 0:               # swapper paid token0 in
                    f0 = a0 * fr / 1e6
                    tot += f0 * price / 10 ** d1
                    notional += a0 / 10 ** d0
                elif a1 > 0:
                    f1 = a1 * fr / 1e6
                    tot += f1 / 10 ** d1
                    notional += (a1 / 10 ** d1) * price
                nsw += 1
            cur = to + 1
        if bad:
            print(f"  {a}/{b} {fee}: fetch failed", flush=True)
            continue
        per_yr = tot * 365 / days
        rows.append((per_yr, per_yr / cap * 100, a, b, fee, nsw, notional / max(nsw, 1)))

    rows.sort(reverse=True)
    print(f"\nfee budget per pool, {days} days to block {head}, capital ${cap:,.0f}")
    print(f"{'$/yr of fees':>14s} {'ceiling APR':>12s} {'pool':>16s} {'fee':>5s} {'swaps/day':>10s} {'avg swap $':>11s}")
    for per_yr, capr, a, b, fee, nsw, sz in rows:
        print(f"{per_yr:14,.0f} {capr:11.2f}% {a + '/' + b:>16s} {fee:5d} {nsw/days:10.0f} {sz:11,.0f}")
    print("\n'ceiling APR' is what a band that captured 100% of the pool's fees would earn on that capital.")
    print("Measured bands capture 60-80%. Anything near 0 cannot pay a sleeve at this size.")
    json.dump(rows, open("budget.json", "w"), indent=1)


if __name__ == "__main__":
    main()
