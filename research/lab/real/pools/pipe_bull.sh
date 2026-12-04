#!/bin/sh
# usage: pipe_bull.sh TAG LIQTAG POOLID   (run from scratchpad); swaps for the bull window, exact rebuild from existing liquidity history
B0=22378153; B1=23665072
cd real
[ -s swaps_$1_bull_win.json ] || { python3 -I fetch_window.py 0 $3 $1_bull $B0 $B1 > fetchw_$1_bull.log 2>&1 || { echo "$1 bull swaps failed"; exit 1; }; }
cd ..
[ -s real/swaps_$1_bull_exact.json ] || python3 -I /Users/mac/Work/atrium-hack/research/lab/real/segmentize.py real/swaps_$1_bull_win.json real/liq_$2.json real/swaps_$1_bull_exact.json > seg_$1_bull.log 2>&1
echo "$1 bull done: $(tail -1 seg_$1_bull.log | cut -c1-110)"
