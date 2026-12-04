import json, urllib.request, sys, time
RPCS = ["https://rpc.mevblocker.io", "https://eth.drpc.org", "https://gateway.tenderly.co/public/mainnet"]
b0, b1, step = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
blocks = list(range(b0, b1 + 1, step)) + [b1]; out = {}
for i in range(0, len(blocks), 10):
    chunk = blocks[i:i + 10]
    body = [{"jsonrpc": "2.0", "id": b, "method": "eth_getBlockByNumber", "params": [hex(b), False]} for b in chunk]
    for k in range(12):
        try:
            req = urllib.request.Request(RPCS[k % len(RPCS)], data=json.dumps(body).encode(), headers={"content-type": "application/json", "user-agent": "Mozilla/5.0"})
            res = json.load(urllib.request.urlopen(req, timeout=30)); break
        except Exception as e:
            time.sleep(2 + k); res = []
    time.sleep(0.2)
    for r in res:
        if r.get("result"): out[r["id"]] = int(r["result"]["timestamp"], 16)
json.dump(sorted(out.items()), open(sys.argv[4], "w")); print(len(out), "of", len(blocks))
