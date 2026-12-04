import json, urllib.request, time, sys
import os
RPCS=["https://rpc.mevblocker.io","https://eth.drpc.org","https://gateway.tenderly.co/public/mainnet"]
PM="0x000000000004444c5dc75cB358380D2e3dE08A90"
POOL=sys.argv[1]; START=int(sys.argv[2]); TAG=sys.argv[3]
TOPIC="0xf208f4912782fd25c7f114ca3723a2d5dd6f3bcc3ac8db5af63baa85f711d5ec"
def call(method,params,tries=14):
    for k in range(tries):
        try:
            req=urllib.request.Request(RPCS[k % len(RPCS)],data=json.dumps({"jsonrpc":"2.0","id":1,"method":method,"params":params}).encode(),headers={"content-type":"application/json","user-agent":"Mozilla/5.0"})
            r=json.load(urllib.request.urlopen(req,timeout=90))
            if "result" in r: return r["result"]
        except Exception as e: time.sleep(min(30, 2**k))
    return None
def s256(x):
    v=int(x,16); return v-(1<<256) if v>=(1<<255) else v
def s24(x):
    v=int(x[-6:],16); return v-(1<<24) if v>=(1<<23) else v
head=int(call("eth_blockNumber",[]),16); rows=[]; cur=START; n=0
while cur<=head:
    to=min(cur+9999,head)
    r=call("eth_getLogs",[{"address":PM,"fromBlock":hex(cur),"toBlock":hex(to),"topics":[TOPIC,POOL]}])
    if r is None: print("FAILED",cur,to,flush=True); sys.exit(1)
    for lg in r:
        d=lg["data"][2:]; w=[d[i*64:(i+1)*64] for i in range(4)]
        rows.append((int(lg["blockNumber"],16),int(lg["logIndex"],16),s24(w[0]),s24(w[1]),s256(w[2])))
    cur=to+1; n+=1
    if n%10==0: print(cur,head,len(rows),flush=True)
json.dump({"head":head,"rows":rows},open(f"liq_{TAG}.json","w")); print("DONE",len(rows),flush=True)
