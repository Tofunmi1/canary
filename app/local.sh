#!/bin/sh
# a fresh local chain with Canary, both strategies and a funded test fund, then the website on top of it.
# ctrl-c stops both. every start is a clean chain.
#   app/local.sh          chain + website (npm run dev)
#   app/local.sh chain    chain only, e.g. when a preview server is already running
set -e
MODE=$1
cd "$(dirname "$0")/.."
RPC=http://127.0.0.1:8545

if cast block-number --rpc-url $RPC >/dev/null 2>&1; then
  echo "something is already listening on $RPC. stop it first." >&2
  exit 1
fi
forge build >/dev/null
python3 -I app/abi.py >/dev/null

anvil --silent --port 8545 &
ANVIL=$!
trap 'kill $ANVIL 2>/dev/null' EXIT INT TERM
for _ in $(seq 1 100); do
  cast block-number --rpc-url $RPC >/dev/null 2>&1 && break
  perl -e 'select(undef,undef,undef,0.1)'
done

# anvil's own unlocked accounts
set -- $(cast rpc eth_accounts --rpc-url $RPC | tr -d '[]"' | tr ',' ' ')
mkdir -p app/public/data
ADMIN=$1 DEPOSITOR=$2 CURATOR=$3 NEWCOMER=$4 env -u LAB_FORK_URL forge script script/Local.s.sol \
  --rpc-url $RPC --broadcast --unlocked --sender "$1" --non-interactive >/dev/null
# two hours of made up trading, so the charts have something to show
field() { python3 -I -c "import json;print(json.load(open('app/public/data/local.json'))['$1'])"; }
MARKET=$(field market)
HOOK=$(field hook)
for move in 6 9 -4 12 3 -8 -11 -5 7 14 10 -3 -9 -14 -6 4 8 2 -7 5 11 -2 -5 3; do
  cast rpc evm_increaseTime 300 --rpc-url $RPC >/dev/null
  cast send "$MARKET" 'step(int24,uint256,uint256,uint32[],address[],bool,address)' --rpc-url $RPC --unlocked --from "$2" \
    --gas-limit 20000000 -- "$move" 2 40000000000000000000 '[]' '[]' false "$HOOK" >/dev/null
done

echo "local Canary is up on $RPC"

if [ "$MODE" = chain ]; then wait $ANVIL; fi
cd app && npm run dev
