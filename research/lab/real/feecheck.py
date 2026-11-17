import json, urllib.request, math
RPC="https://gateway.tenderly.co/public/mainnet"
PM="0x000000000004444c5dc75cB358380D2e3dE08A90"; POOL="0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27"
def call(m,p):
    req=urllib.request.Request(RPC,data=json.dumps({"jsonrpc":"2.0","id":1,"method":m,"params":p}).encode(),headers={"content-type":"application/json","user-agent":"Mozilla/5.0"})
    r=json.load(urllib.request.urlopen(req,timeout=60)); return r
from hashlib import sha3_256
# keccak via eth_call-free path: use cast for the slot
import subprocess
slot=subprocess.check_output(["cast","index","bytes32",POOL,"6"]).decode().strip()
g0slot=hex(int(slot,16)+1); 
def extsload(slot,block):
    data="0x1e2eaeaf"+slot[2:].rjust(64,"0")   # extsload(bytes32)
    r=call("eth_call",[{"to":PM,"data":data},hex(block)])
    return int(r["result"],16) if "result" in r else r
d=json.load(open("swaps_180d.json")); b0=d["rows"][0][0]; b1=d["rows"][-1][0]
g0a=extsload(g0slot,b0-1); g0b=extsload(g0slot,b1)
g1slot=hex(int(slot,16)+2); g1a=extsload(g1slot,b0-1); g1b=extsload(g1slot,b1)
print("blocks",b0,b1); print("on-chain d(feeGrowthGlobal0)/2^128 =",(g0b-g0a)/2**128," d(global1)/2^128 =",(g1b-g1a)/2**128)
def sgn(v):
    v&=(1<<128)-1
    return v-(1<<128) if v>=(1<<127) else v
R=d["rows"]; prev=None; e0=0.0; e1=0.0; e0pre=0.0; e1pre=0.0; Lprev=None
for r in R:
    sp=r[4]/2**96; a0=sgn(r[2]); a1=sgn(r[3]); L=r[5]
    if prev is not None and sp!=prev:
        if sp<prev: f=abs(a0)*500/1e6; e0+=f/L; e0pre+=f/(Lprev if Lprev else L)
        else:       f=abs(a1)*500/1e6; e1+=f/L; e1pre+=f/(Lprev if Lprev else L)
    prev=sp; Lprev=L
print("event-derived  sum(fee/L_post) token0 =",e0," token1 =",e1)
print("event-derived  sum(fee/L_pre ) token0 =",e0pre," token1 =",e1pre)
print("ratio post/onchain: token0 %.4f token1 %.4f"%(e0/((g0b-g0a)/2**128), e1/((g1b-g1a)/2**128)))
print("ratio pre/onchain : token0 %.4f token1 %.4f"%(e0pre/((g0b-g0a)/2**128), e1pre/((g1b-g1a)/2**128)))
