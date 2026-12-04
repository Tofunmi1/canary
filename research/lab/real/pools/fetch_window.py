import json, urllib.request, time, sys
import os
RPCS=["https://rpc.mevblocker.io","https://eth.drpc.org","https://gateway.tenderly.co/public/mainnet"]
PM="0x000000000004444c5dc75cB358380D2e3dE08A90"
POOL=sys.argv[2]; TAG=sys.argv[3]; START=int(sys.argv[4]); END=int(sys.argv[5])
TOPIC="0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"
def call(method,params,tries=14):
    for k in range(tries):
        try:
            req=urllib.request.Request(RPCS[k % len(RPCS)],data=json.dumps({"jsonrpc":"2.0","id":1,"method":method,"params":params}).encode(),headers={"content-type":"application/json","user-agent":"Mozilla/5.0"})
            r=json.load(urllib.request.urlopen(req,timeout=60))
            if "result" in r: return r["result"]
        except Exception as e:
            time.sleep(min(30, 2**k))
    return None
def s128(x): 
    v=int(x,16); return v-(1<<128) if v>=(1<<127) else v
def s24(x):
    v=int(x[-6:],16); return v-(1<<24) if v>=(1<<23) else v
head=END; days=int(sys.argv[1]); span=10000
start=START
# calibrate timestamps
b0=call("eth_getBlockByNumber",[hex(start),False]); b1=call("eth_getBlockByNumber",[hex(head),False])
t0=int(b0["timestamp"],16); t1=int(b1["timestamp"],16)
print("block",start,"->",head,"time",t0,"->",t1,"sec/block",(t1-t0)/(head-start),flush=True)
rows=[]; cur=start; n=0
while cur<head:
    to=min(cur+span-1,head)
    r=call("eth_getLogs",[{"address":PM,"fromBlock":hex(cur),"toBlock":hex(to),"topics":[TOPIC,POOL]}])
    if r is None: print("FAILED range",cur,to,flush=True); sys.exit(1)
    for lg in r:
        d=lg["data"][2:]; w=[d[i*64:(i+1)*64] for i in range(6)]
        rows.append((int(lg["blockNumber"],16),int(lg["logIndex"],16),s128(w[0]),s128(w[1]),int(w[2],16),int(w[3],16),s24(w[4]),int(w[5],16)))
    cur=to+1; n+=1
    if n%20==0: print(f"{cur-start}/{head-start} blocks, {len(rows)} swaps",flush=True)
json.dump({"t0":t0,"t1":t1,"b0":start,"b1":head,"rows":rows},open(f"swaps_{TAG}_win.json","w"))
print("DONE",len(rows),"swaps",flush=True)
