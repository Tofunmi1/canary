#!/bin/sh
# all pools, same configuration (guard, daily stop, valid betting, hourly rule B, raw); 3 at a time
cat > /tmp/canary_jobs_$$.txt <<'J'
ethusdc500 vol swaps_eth500_exact.json bin bn1s_full.npz DEC=-12
ethusdc3000 vol swaps_eth3000_exact.json bin bn1s_full.npz DEC=-12
ethusdt500 vol swaps_ethusdt500_exact.json bin bn1s_full.npz DEC=-12
ethusdt3000 vol swaps_ethusdt3000_exact.json bin bn1s_full.npz DEC=-12
wbtcusdc500 vol swaps_wbtcusdc500_exact.json bin bn1s_BTCUSDT.npz DEC=-2
wbtcusdc3000 vol swaps_wbtcusdc3000_exact.json bin bn1s_BTCUSDT.npz DEC=-2
usdccbbtc3000 vol swaps_usdccbbtc3000_exact.json bin bn1s_BTCUSDT.npz DEC=2 INV=1 USD1=72242 DEC1=8
ethwbtc100 vol swaps_ethwbtc100_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8
ethwbtc500 vol swaps_ethwbtc500_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8
ethwbtc3000 vol swaps_ethwbtc3000_exact.json bin bn1s_ETHBTC.npz DEC=-10 USD1=72242 DEC1=8
ethuni3000 vol swaps_ethuni3000_exact.json bin bn1s_full.npz REF2=bn1s_UNIUSDT.npz DEC=0 USD1=UNIP DEC1=18
ethlink3000 vol swaps_ethlink3000_exact.json bin bn1s_full.npz REF2=bn1s_LINKUSDT.npz DEC=0 USD1=LINKP DEC1=18
usdcusdt_a stable swaps_stable7_exact.json one -
usdcusdt_b stable swaps_stable8_exact.json one -
J
sed -i '' "s/UNIP/$UNIP/; s/LINKP/$LINKP/" /tmp/canary_jobs_$$.txt
grep -v '^#' /tmp/canary_jobs_$$.txt | while read line; do f=$(echo $line | awk '{print $3}'); [ -s real/$f ] && echo $line || echo "SKIP missing $f" >&2; done | xargs -P 3 -L 1 sh runpool.sh
echo ALL RUNS DONE
