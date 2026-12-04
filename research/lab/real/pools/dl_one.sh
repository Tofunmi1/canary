#!/bin/sh
# usage: dl_one.sh SYMBOL DAY  -> bull_SYMBOL/SYMBOL-1s-DAY.zip (retries)
D=bull_$1; mkdir -p $D; f=$1-1s-$2.zip
[ -s $D/$f ] && exit 0
for k in 1 2 3 4; do curl -sf -m 300 -o $D/$f.part https://data.binance.vision/data/spot/daily/klines/$1/1s/$f && mv $D/$f.part $D/$f && exit 0; sleep 2; done
echo "miss $1 $2"
