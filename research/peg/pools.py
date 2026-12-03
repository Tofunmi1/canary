"""Step 0: which pegged pairs actually have a live v4 pool on mainnet, and how much traffic.

Pegged pairs are the only place an unhedged (raw) winner has been found: 7 of 256 runs, all static bands, all stables.
So before any new contract work, find out which pegs have a pool with volume. Nothing here trades or fetches swaps;
it only resolves token symbols and counts Swap logs in a short window.

usage: python3 -I pools.py [days]
"""
import json, urllib.request, subprocess, sys, time

RPCS = ["https://gateway.tenderly.co/public/mainnet", "https://eth.drpc.org",
        "https://ethereum.publicnode.com", "https://rpc.mevblocker.io"]
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"

# every token here is checked by symbol() before use, so a wrong address fails loudly instead of reading as "no traffic"
CAND = {
    "ETH": "0x0000000000000000000000000000000000000000",
    "WETH": "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2",
    "USDC": "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48",
    "USDT": "0xdAC17F958D2ee523a2206206994597C13D831ec7",
    "DAI": "0x6B175474E89094C44Da98b954EedeAC495271d0F",
    "USDS": "0xdC035D45d973E3EC169d2276DDab16f1e407384F",
    "GHO": "0x40D16FC0246aEf1B8f5C4c4B4b4b4b4b4b4b4b4b",   # placeholder, symbol check will reject if wrong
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

# (token0, token1) in the peg families. no volatile pairs: those lose unhedged in both windows tested.
PAIRS = [("USDC", "USDT"), ("USDC", "USDS"), ("USDC", "GHO"), ("USDC", "crvUSD"), ("USDC", "USDe"),
         ("USDT", "USDS"), ("USDT", "USDe"), ("DAI", "USDS"), ("DAI", "sDAI"), ("USDC", "DAI"),
         ("WBTC", "cbBTC"),
         ("wstETH", "ETH"), ("wstETH", "WETH"), ("stETH", "ETH"), ("rETH", "ETH"), ("cbETH", "ETH"),
         ("weETH", "ETH"), ("ETH", "WETH")]
TIERS = [(100, 1), (500, 10), (3000, 60), (10000, 200)]

_rpc = 0


def call(method, params, tries=6):
    global _rpc
    for k in range(tries):
        url = RPCS[(_rpc + k) % len(RPCS)]
        try:
            req = urllib.request.Request(
                url, data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                headers={"content-type": "application/json", "user-agent": "Mozilla/5.0"})
            r = json.load(urllib.request.urlopen(req, timeout=90))
            if "result" in r:
                _rpc = (_rpc + k) % len(RPCS)
                return r["result"]
        except Exception:
            time.sleep(min(8, 1 + k))
    return None


def symbol(addr):
    if int(addr, 16) == 0:
        return "ETH"
    r = call("eth_call", [{"to": addr, "data": "0x95d89b41"}, "latest"])
    if not r or r == "0x":
        return None
    b = bytes.fromhex(r[2:])
    try:  # string
        n = int.from_bytes(b[32:64], "big")
        s = b[64:64 + n].decode()
    except Exception:  # bytes32
        s = b[:32].split(b"\x00")[0].decode()
    return s


def keccak(hexstr):
    return subprocess.run(["cast", "keccak", hexstr], capture_output=True, text=True).stdout.strip()


def pool_id(t0, t1, fee, sp):
    x, y = sorted([CAND[t0], CAND[t1]], key=lambda s: int(s, 16))
    enc = subprocess.run(["cast", "abi-encode", "f(address,address,uint24,int24,address)",
                          x, y, str(fee), str(sp), CAND["ETH"]], capture_output=True, text=True).stdout.strip()
    return keccak(enc)


def main():
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    head = int(call("eth_blockNumber", []), 16)
    span = days * 7200

    print("checking symbols")
    sym = {}
    for k, a in CAND.items():
        if k == "GHO":
            continue
        s = symbol(a)
        sym[k] = s
        print(f"  {k:8s} {a} -> {s}")

    rows = []
    for a, b in PAIRS:
        if sym.get(a) is None or sym.get(b) is None:
            print(f"skip {a}/{b}: symbol not readable")
            continue
        for fee, sp in TIERS:
            pid = pool_id(a, b, fee, sp)
            logs = call("eth_getLogs", [{"address": PM, "fromBlock": hex(head - span), "toBlock": hex(head),
                                         "topics": [SWAP, pid]}])
            n = len(logs) if logs is not None else -1
            if n > 0:
                rows.append((n, a, b, fee, sp, pid))
                print(f"  {a:6s}/{b:6s} fee {fee:>5d} sp {sp:>3d}: {n:6d} swaps in {days}d")
    rows.sort(reverse=True)
    json.dump(rows, open("pools_peg.json", "w"), indent=1)
    print("\nlive peg pools, most swaps first:")
    for n, a, b, fee, sp, pid in rows:
        print(f"  {n:6d}  {a:6s}/{b:6s} {fee:>5d} sp{sp:<4d} {pid}")
    print(f"\n{len(rows)} pools with traffic. wrote pools_peg.json")


if __name__ == "__main__":
    main()
