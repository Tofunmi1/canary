import json, urllib.request, time, subprocess
RPC = "https://gateway.tenderly.co/public/mainnet"; PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
SWAP = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"
T = {"ETH": "0x0000000000000000000000000000000000000000", "USDC": "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48",
     "USDT": "0xdAC17F958D2ee523a2206206994597C13D831ec7", "WBTC": "0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599",
     "cbBTC": "0xcbB7C0000aB88B473b1f5aFd9ef808440eed33Bf", "DAI": "0x6B175474E89094C44Da98b954EedeAC495271d0F",
     "UNI": "0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984", "LINK": "0x514910771AF9Ca656af840dff83E8264EcF986CA",
     "PEPE": "0x6982508145454Ce325dDbE47a25d4ec3d2311933", "WETH": "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"}
PAIRS = [("ETH","USDC"),("ETH","USDT"),("ETH","WBTC"),("ETH","cbBTC"),("ETH","DAI"),("ETH","UNI"),("ETH","LINK"),("ETH","PEPE"),
         ("WBTC","USDC"),("cbBTC","USDC"),("WBTC","USDT"),("USDC","USDT"),("WETH","USDC")]
TIERS = [(100, 1), (500, 10), (3000, 60), (10000, 200)]
def call(m, p):
    for k in range(5):
        try:
            r = json.load(urllib.request.urlopen(urllib.request.Request(RPC, data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": m, "params": p}).encode(), headers={"content-type": "application/json", "user-agent": "Mozilla/5.0"}), timeout=60))
            if "result" in r: return r["result"]
        except Exception: time.sleep(1 + k)
    return None
head = int(call("eth_blockNumber", []), 16); out = []
for a, b in PAIRS:
    x, y = sorted([T[a], T[b]], key=lambda s: int(s, 16)); n0, n1 = (a, b) if x == T[a] else (b, a)
    for fee, sp in TIERS:
        enc = subprocess.run(["cast", "abi-encode", "f(address,address,uint24,int24,address)", x, y, str(fee), str(sp), T["ETH"]], capture_output=True, text=True).stdout.strip()
        pid = subprocess.run(["cast", "keccak", enc], capture_output=True, text=True).stdout.strip()
        logs = call("eth_getLogs", [{"address": PM, "fromBlock": hex(head - 50000), "toBlock": hex(head), "topics": [SWAP, pid]}])
        n = len(logs) if logs is not None else -1
        if n: out.append((n, f"{n0}/{n1}", fee, sp, pid))
        print(f"{n0:>5s}/{n1:<5s} fee {fee:>5d}: {n:6d} swaps in 7d", flush=True)
json.dump(sorted(out, reverse=True), open("pools_active.json", "w"))
