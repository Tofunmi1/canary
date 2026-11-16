#!/usr/bin/env python3
"""Fetch real Uniswap v3 USDC/WETH 0.05% swaps + Binance ETHUSDT 1s closes for a recent window. Writes JSON to the data dir given as argv[1]."""
import json, sys, time, urllib.request, os
OUT = sys.argv[1]; HOURS = float(sys.argv[2]) if len(sys.argv) > 2 else 48
POOL = "0x88e6a0c2ddd26feeb64f039a2c41296fcb3f5640"
SWAP = "0xc42079f94a6350d7e6235f29174924f928cc2ac818eb64fed8004e115fbcca67"
URLS = ["https://eth-mainnet.public.blastapi.io", "https://ethereum-rpc.publicnode.com", "https://eth.drpc.org"]
def rpc(method, params, tries=6):
    last = None
    for i in range(tries):
        url = URLS[i % len(URLS)]
        try:
            req = urllib.request.Request(url, data=json.dumps({"jsonrpc":"2.0","id":1,"method":method,"params":params}).encode(),
                                         headers={"Content-Type":"application/json","User-Agent":"research-client"})
            r = json.loads(urllib.request.urlopen(req, timeout=40).read())
            if "error" in r: last = r["error"]; time.sleep(1); continue
            return r["result"]
        except Exception as e: last = str(e); time.sleep(1)
    raise RuntimeError(f"{method} failed: {last}")
def s256(x): x = int(x, 16); return x - (1 << 256) if x >> 255 else x
def parse(l):
    d = l["data"][2:]; w = [d[i:i+64] for i in range(0, 320, 64)]
    return dict(block=int(l["blockNumber"],16), idx=int(l["logIndex"],16), tx=int(l["transactionIndex"],16),
                a0=s256("0x"+w[0]), a1=s256("0x"+w[1]), sqrtP=int(w[2],16), L=int(w[3],16), tick=int(s256("0x"+w[4])))
def logs(lo, hi):
    try:
        return rpc("eth_getLogs", [{"fromBlock":hex(lo),"toBlock":hex(hi),"address":POOL,"topics":[SWAP]}])
    except RuntimeError:
        if hi - lo < 20: raise
        mid = (lo+hi)//2; return logs(lo, mid) + logs(mid+1, hi)
head = int(rpc("eth_blockNumber", []), 16) - 30
lo = head - int(HOURS*300)
swaps = []; step = 800; b = lo
while b <= head:
    e = min(b+step-1, head); swaps += [parse(l) for l in logs(b, e)]; b = e+1
    print("blocks", b-lo, "/", head-lo, "swaps", len(swaps), flush=True)
blk = lambda n: int(rpc("eth_getBlockByNumber", [hex(n), False])["timestamp"], 16)
t_lo, t_hi = blk(lo), blk(head)
chk = [(n, blk(n)) for n in (lo + (head-lo)*k//5 for k in range(1,5))]
dev = max(abs(t - (t_lo + (n-lo)*(t_hi-t_lo)/(head-lo))) for n, t in chk)
print("timestamps", t_lo, t_hi, "linear-interp max deviation (s):", dev)
# Binance 1s closes
closes = {}; t = t_lo - 60
while t <= t_hi + 60:
    u = f"https://data-api.binance.vision/api/v3/klines?symbol=ETHUSDT&interval=1s&startTime={t*1000}&limit=1000"
    rows = json.loads(urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent":"research-client"}), timeout=40).read())
    if not rows: break
    for r in rows: closes[int(r[0])//1000] = float(r[4])
    t = int(rows[-1][0])//1000 + 1
print("binance 1s rows", len(closes))
json.dump(dict(lo=lo, head=head, t_lo=t_lo, t_hi=t_hi, swaps=swaps), open(os.path.join(OUT,"swaps.json"),"w"))
json.dump(closes, open(os.path.join(OUT,"binance.json"),"w"))
print("done")
