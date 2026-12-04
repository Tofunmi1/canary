#!/bin/sh
# all pools, same configuration (guard, daily stop, valid betting, hourly rule B, raw); 3 at a time
cat > /tmp/canary_jobs_$$.txt <<'J'
ethusdc500_s5 vol swaps_eth500_exact.json bin bn1s_full.npz DEC=-12 STOPB=0.005
ethusdc3000_s5 vol swaps_eth3000_exact.json bin bn1s_full.npz DEC=-12 STOPB=0.005
ethusdt500_s5 vol swaps_ethusdt500_exact.json bin bn1s_full.npz DEC=-12 STOPB=0.005
ethusdt3000_s5 vol swaps_ethusdt3000_exact.json bin bn1s_full.npz DEC=-12 STOPB=0.005
wbtcusdc500_s5 vol swaps_wbtcusdc500_exact.json bin bn1s_BTCUSDT.npz DEC=-2 STOPB=0.005
wbtcusdc3000_s5 vol swaps_wbtcusdc3000_exact.json bin bn1s_BTCUSDT.npz DEC=-2 STOPB=0.005
usdccbbtc3000_s5 vol swaps_usdccbbtc3000_exact.json bin bn1s_BTCUSDT.npz DEC=2 INV=1 USD1=72242 DEC1=8 STOPB=0.005
ethwbtc100_s5 vol swaps_ethwbtc100_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8 STOPB=0.005
ethwbtc500_s5 vol swaps_ethwbtc500_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8 STOPB=0.005
ethwbtc3000_s5 vol swaps_ethwbtc3000_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8 STOPB=0.005
ethuni3000_s5 vol swaps_ethuni3000_exact.json bin bn1s_full.npz REF2=bn1s_UNIUSDT.npz DEC=0 USD1=UNIP DEC1=18 STOPB=0.005
ethlink3000_s5 vol swaps_ethlink3000_exact.json bin bn1s_full.npz REF2=bn1s_LINKUSDT.npz DEC=0 USD1=LINKP DEC1=18 STOPB=0.005


J
sed -i '' "s/UNIP/$UNIP/; s/LINKP/$LINKP/" /tmp/canary_jobs_$$.txt
grep -v '^#' /tmp/canary_jobs_$$.txt | while read line; do f=$(echo $line | awk '{print $3}'); [ -s real/$f ] && echo $line || echo "SKIP missing $f" >&2; done | xargs -P 3 -L 1 sh runpool.sh
echo ALL RUNS DONE
