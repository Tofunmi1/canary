#!/bin/sh
# usage: run_v2.sh TAG SWAPS REF NPZ [env...]  -> sum_TAG_v2.json (full rule, raw baselines, decomposition)
TAG=$1; SW=$2; REF=$3; NPZ=$4; shift 4
env BLOCKTS=blockts_all.json GUARDBP=200 STOPB=0.005 KMAX=50 RBH=1 ORCS=0.005:3600 "$@" SUMMARY=sum_${TAG}_v2.json python3 -I judge.py real/$SW $REF $NPZ > o_${TAG}_v2.txt 2>&1
echo "$TAG exit $?"
