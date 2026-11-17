import json, urllib.request, subprocess, sys
RPC="https://gateway.tenderly.co/public/mainnet"; PM="0x000000000004444c5dc75cB358380D2e3dE08A90"
POOL=sys.argv[1]; LPFEE=int(sys.argv[2]); RAW=json.load(open(sys.argv[3])); EX=json.load(open(sys.argv[4]))
def call(m,p):
    req=urllib.request.Request(RPC,data=json.dumps({"jsonrpc":"2.0","id":1,"method":m,"params":p}).encode(),headers={"content-type":"application/json","user-agent":"Mozilla/5.0"})
    return json.load(urllib.request.urlopen(req,timeout=60))
slot=subprocess.check_output(["cast","index","bytes32",POOL,"6"]).decode().strip()
def ext(off,block):
    s=hex(int(slot,16)+off); r=call("eth_call",[{"to":PM,"data":"0x1e2eaeaf"+s[2:].rjust(64,"0")},hex(block)]); return int(r["result"],16)
b0=RAW["rows"][0][0]; b1=RAW["rows"][-1][0]
g0=(ext(1,b1)-ext(1,b0-1))/2**128; g1=(ext(2,b1)-ext(2,b0-1))/2**128
def sgn(v):
    v&=(1<<128)-1; return v-(1<<128) if v>=(1<<127) else v
# the on-chain counters include the first swap's block; our rows skip the first swap, so compare on blocks b0+1..b1 by recomputing the chain delta from the first row's block end
g0=(ext(1,b1)-ext(1,RAW["rows"][0][0]))/2**128; g1=(ext(2,b1)-ext(2,RAW["rows"][0][0]))/2**128
def acc(rows,exact):
    pre=None; e0=e1=0.0
    for r in rows:
        sp=r[4]/2**96; a0=abs(sgn(r[2])); a1=abs(sgn(r[3])); L=r[5]
        if pre is not None and sp!=pre and L>0:
            if sp<pre: e0+=a0*LPFEE/1e6/L
            else: e1+=a1*LPFEE/1e6/L
        pre=sp
    return e0,e1
a0,a1=acc(RAW["rows"],False); x0,x1=acc(EX["rows"],True)
print("on-chain d(feeGrowthGlobal)/2^128:  token0 %.6e  token1 %.6e"%(g0,g1))
print("approx (post-swap L):  token0 %.6e (ratio %.3f)  token1 %.6e (ratio %.3f)"%(a0,a0/g0,a1,a1/g1))
print("exact  (segments):     token0 %.6e (ratio %.3f)  token1 %.6e (ratio %.3f)"%(x0,x0/g0,x1,x1/g1))
