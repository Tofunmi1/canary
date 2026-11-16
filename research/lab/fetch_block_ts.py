import json, sys, time, urllib.request, os
D = sys.argv[1]
db = json.load(open(os.path.join(D, "swaps.json")))
blocks = sorted({s["block"] for s in db["swaps"]})
URLS = ["https://eth-mainnet.public.blastapi.io", "https://ethereum-rpc.publicnode.com", "https://eth.drpc.org"]
out = {}; CH = 40
def batch(bs):
    last = None
    for i in range(8):
        url = URLS[i % len(URLS)]
        try:
            payload = [{"jsonrpc":"2.0","id":n,"method":"eth_getBlockByNumber","params":[hex(n), False]} for n in bs]
            req = urllib.request.Request(url, data=json.dumps(payload).encode(), headers={"Content-Type":"application/json","User-Agent":"research-client"})
            r = json.loads(urllib.request.urlopen(req, timeout=60).read())
            if isinstance(r, list) and all("result" in x and x["result"] for x in r):
                return {x["id"]: int(x["result"]["timestamp"], 16) for x in r}
            last = str(r)[:150]
        except Exception as e: last = str(e)
        time.sleep(1.5)
    raise RuntimeError(last)
for i in range(0, len(blocks), CH):
    out.update(batch(blocks[i:i+CH]))
    if (i // CH) % 20 == 0: print(i, "/", len(blocks), flush=True)
json.dump({str(k): v for k, v in out.items()}, open(os.path.join(D, "block_ts.json"), "w"))
print("done", len(out))
