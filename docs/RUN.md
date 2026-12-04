# Run Canary yourself (Foundry)

All from the repository root. No RPC, no keys, no chain to start.

## 1. Run the examples
```bash
forge build
forge test --match-contract '^Examples$' -vv
```
Everything is in **`test/examples/Examples.t.sol`**. Real v4 PoolManager and the real hook. The tokens, price feed and
traders are made up.

| run one | shows | what you should see |
|---|---|---|
| `forge test --match-contract Examples --match-test test_1_ -vv` | first deposit to last exit: deposit, open, earn, fee, close, leave | W about 1.11, a fee released after 21 days, depositors paid back |
| `forge test --match-contract Examples --match-test test_2_ -vv` | a good period, then a bad one | +0.13% and W up, then -1.2% and W down, fee record below zero |
| `forge test --match-contract Examples --match-test test_3_ -vv` | sells before a rise | no gain, and about 200 bps behind full range, so later gains are held back |
| `forge test --match-contract Examples --match-test test_4_ -vv` | a strategy you write | `Recenter` over 4 periods: wealth up in 3, slightly down in the last |
| `forge test --match-contract Examples --match-test test_5_ -vv` | what is refused | a stranger, too much money, scoring twice |
| `forge test --match-contract Examples --match-test test_6_ -vv` | lending to a vault | the vaults interest goes to the fund |

Use `-vvvv` to see every call. In the output, amounts are in token1, the price starts at 1, and each "period" is scored
by one `poke`.

## 2. The calls, in the order they happen
| who | call | does |
|---|---|---|
| first depositor | `bootstrap(book, max0, max1, to)` | starts a fund |
| depositor | `deposit(book, units, max0, max1, to)` / `exit(book, units, to)` | in and out |
| curator | `openSleeve(book, strategy, value, bond)` | gets a small part of the fund |
| curator | `run(sleeve, data)` | calls your strategy's `onSession`, then checks the result |
| anyone | `poke()` | ends the period, scores every sleeve |
| curator | `fund(sleeve, value)` / `release(sleeve, bps)` | more or less money, within what wealth allows |
| admin, then curator | `allowReceipt(vault, true)`, `lend` / `redeemOutside` | money outside the pool |
| anyone | `releaseVested(sleeve)` | hands the curator fees that have waited 21 days |
| curator | `close(sleeve)`, a day later `withdrawBond(sleeve)` | leave |

## 3. Write your own strategy
1. Copy `Recenter` at the top of the examples file.
2. Inside `onSession`: `hook.lp(lo, hi, liquidity)`, `hook.swap(zeroForOne, amount, priceLimit)`, `hook.inventory()`
   (what you have right now), `hook.positionLimit()` (how much may be in the pool).
3. **Check who is calling.** Anyone can call `hook.run`.
4. Use it in `test_4_`: deploy it, open a sleeve with its address, `c.run(id, yourData)`.
5. Change the made up market in that test: `_volume(trips, size)` and `_moveBy(bps)` (price move, 100 = 1%).

If a run is refused: `OverCap` = too much in the pool or in the sleeve (trim with `positionLimit`), `Deviation` = pool
too far from the feed, a leak or price error = a swap gave away too much.

### The advanced one
```bash
forge test --match-contract AdaptiveMMExample -vv
```
`src/periphery/AdaptiveMarketMaker.sol`: five ranges that follow volatility, lean against inventory, read the depth
around them and step out after jumps. The output draws what is in the pool in each scenario. See `docs/STRATEGIES.md`.

## The website
```bash
cd app && npm install     # once
app/local.sh              # from the repo root: a fresh local chain, then the website. ctrl-c stops both
```
Everything is on a local chain with test tokens. Nothing is signed with a key of yours.

| address | what |
|---|---|
| `/` | the landing page. needs no chain. "A real ETH day, run through Canary" replays real days of the Uniswap USDC/ETH 0.05% pool through the real contracts: five range days (ETH ended within 1% and its high to low was 4% or less) and three trend days. Regenerate with `app/export.sh <days>` (needs the raw days in `test/lab/data/raw`, fetched by `test/lab/data/fetch.py`) |
| `/try` | **the story**: add a strategy, let it trade, check it, see why its limit moved. Then run a bad manager and watch the record fall and the fund refuse more losses |
| `/evidence` | the pass rules, the real ETH/USDC market live from mainnet (reads a public node, needs internet), the seven real strategies, the 20% jump, the margin gate, tests and gas. needs no chain (numbers from `test/evidence/run.py`) |
| `/replay` | pick a band width and replay it on 179 real days of USDC/USDT. needs no chain (`app/public/data/replay.json`) |
| `/swap` | (under More, like the rest below) swap tETH and tUSDC, with the pool cut open beside the ticket |
| `/earn` | **Add liquidity** opens one dialog: join the shared fund or pick your own range in the same pool |
| `/earn/range`, `/earn/deposit` | old links open the matching choice on `/earn` |
| `/portfolio` | wallet, fund share, your ranges (collect fees, remove), and the same Add liquidity dialog |
| `/strategies`, `/strategy/<id>` | every strategy, what it did, and chores anyone may do |
| `/manage` | send a General-purpose or Adaptive strategy in, finish setting it up, collect what's waiting |
| `/house` | not part of the product: move the made-up market, get test tokens, test accounts |
| `/house/days` | the recorded-day replay (needs `app/export.sh` once, about 2 min; links like `?day=7&at=140`) |

`app/local.sh` also plays two hours of made-up trading so the charts aren't empty. A chain left alone for two hours
goes into price protection until the market is moved again from `/house`.

Swaps and your own ranges go through `script/local/LocalTrade.sol` (tests: `test/local/`). **Local only**: a real
deployment would use Uniswap's router and position manager, which this site has not been connected to or tried with.

Not in the app: outside vaults, changing a strategy's code, automatic runs, admin actions, a real browser wallet run.

## 4. The other things to run
```bash
# every test, no network
env -u LAB_FORK_URL forge test --no-match-contract StrategyLab --gas-limit 18446744073709551615 --memory-limit 4294967296

# the hook against real mainnet contracts (needs an archive RPC)
LAB_FORK_URL=<your rpc> forge test --match-path 'test/{integrations/*.t.sol,lab/LabAaveFork.t.sol}' -j 1
```
Real market days (the strategy lab) are separate: `test/lab/README.md`. A lab strategy doesnt run in the hook unchanged.

## What the examples dont tell you
`_volume` is friendly trading that brings the price back to where it was, the best case for a narrow range. A positive
score here says **nothing** about whether a strategy earns on a real market. The feed always agrees with the pool.
