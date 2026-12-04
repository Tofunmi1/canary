#!/bin/sh
# usage: runpool.sh TAG KIND(vol|stable) SWAPS REF REFNPZ [env assignments...]
TAG=$1; K=$2; SW=$3; REF=$4; NPZ=$5; shift 5
if [ "$K" = stable ]; then C="GUARDBP=50 STOPB=0.0005 KMAX=1000 RBH=1"; else C="GUARDBP=200 STOPB=0.01 KMAX=50 RBH=1 ORCS=0.005:3600,0.01:3600,0.0025:3600,0.005:21600"; fi
env BLOCKTS=blockts_all.json $C "$@" SUMMARY=sum_$TAG.json python3 -I judge.py real/$SW $REF $NPZ > o_$TAG.txt 2>&1
echo "$TAG exit $?"
