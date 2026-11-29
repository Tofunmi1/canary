# Strategy lab

Your strategy, on real recorded days of the Uniswap USDC/WETH 0.05% pool, in a real v4 pool.

```
./lab.py                     # every strategy, tuning days
./lab.py MyStrategy          # yours, tuning days. change it as much as you like
./lab.py MyStrategy --final  # held out days + a PASS / FAIL verdict. recorded in holdout.log
```
New strategy: copy `strategies/_Template.sol.txt` to `strategies/MyStrategy.sol`. Only settings: which strategy, and
`--capital` in dollars (100,000).

First time (needs an archive RPC, free tier is enough; the 8 days take a few minutes and are not committed):
```
MAINNET_RPC_URL=... python3 test/lab/data/fetch.py
./test/lab/calibrate.py --exact      # days must pass this before lab.py will use them
(cd test/lab/data/raw && shasum -a 256 -c ../MANIFEST.sha256)    # same data as the committed results
```

## What is real and what is assumed
| real, from the chain | assumed |
|---|---|
| starting liquidity at every tick | traders send the same amounts they really sent |
| every swap, add, remove, flash fee, in order | they go elsewhere if the strategy's swap callbacks would give them less, counting the extra gas |
| the fee split (protocol takes a quarter) | arbitrage pulls the pool back if the strategy pushes it off the real price |
| Chainlink updates, at their blocks (what the strategy sees) | USDC is worth 1 dollar |
| gas base fee (24 samples a day) | plus a 1 gwei tip |
| Aave rates, borrow limits, liquidation lines at the day's start | the attacker (below) |

Always on: the strategy pays gas for every transaction; before each one an attacker tries trading ahead of it
(10 sizes up to 64x your money) and does so only if it pays after their gas; informed orders probe anything the
strategy does during swaps and keep what is profitable.

## Pass rules (fixed before any strategy saw the held out days)
Tuning = 4 older days, held out = 4 newer, picked by a date rule. PASS needs all of: nothing reverted; no
liquidation; no perp or borrowed liquidity stand-in used; after gas and attacks, on BOTH groups a better average than
holding and than a full range position; on the held out days better than each on at least 3 of 4; and no OTHER version
of the strategy ever looked at the held out days. `holdout.log` is a record to keep you honest, not a lock: renaming the
strategy or deleting lines gets around it. Commit it.

## What a strategy can do
It is its own contract with its own tokens: any PoolManager call (`env.manager`), the toolkit in `base/LabStrategy.sol`
(ranges, swaps with an oracle price limit, tick bitmap and fee growth reading, price memory, flash via `_atomic`),
`_beforeSwap/_afterSwap` (liquidity around swaps, own fee, own quote), and three outside venues:

| venue | status |
|---|---|
| `env.lend` | borrow limit and a day of interest checked against real Aave (`LabAaveFork.t.sol`). liquidation closes everything and was NOT compared |
| `env.perp` | **never compared with a real venue.** can run, can never pass |
| `env.vol` (borrowed liquidity) | same. its premium is tested to be 1.2x a real position's fees, which is a choice, not a market price |

## Reading the report
`vs hold` is after gas and attacks, % of starting money, per day. `INVALID` = it reverted, no numbers shown.
`turned away` = real trades lost because of the strategy's swap callbacks; near 100% means the result is mostly about
losing the flow. `eth exp`: 0.5 like holding half and half, 0 neutral. The day table shows what ETH did: one big day can
decide an average.

## Limits
One pool. Eight single days is little evidence. Positions start fresh each day. A turn every 15 minutes. The extra
liquidity doesn't change what traders send (it might). No competing strategies. Gas of the strategy is measured in the
test VM. Forge cheatcodes would let a hostile contract cheat: this is for your own strategies.

## Tests
On a fresh clone run `forge build` once first. `forge test --match-path 'test/lab/*'` : cheats the lab refuses, the lab-equals-market checks (on a committed
1,500 block recording), hand worked venue numbers, a random "no money from nothing" test. The Aave comparison runs only
with `LAB_FORK_URL` set.
