# Canary

<p align="center">
  <img src="docs/img/logo.png" alt="canary" width="220" />
</p>

<p align="center">
  <a href="#how-it-works">how it works</a> · <a href="#simulations">simulations</a> · <a href="#tests">tests</a> · <a href="#run-it">run it</a> · <a href="#files">files</a> · <a href="#docs">docs</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/uniswap-v4%20hook-666666?labelColor=333333" alt="uniswap v4 hook" />
  <img src="https://img.shields.io/badge/tests-476%20passing-666666?labelColor=333333" alt="476 tests passing" />
  <img src="https://img.shields.io/badge/solidity-0.8.38-666666?labelColor=333333" alt="solidity 0.8.38" />
  <img src="https://img.shields.io/badge/hook%20size-20.4%20KB%20of%2024.6-666666?labelColor=333333" alt="hook size" />
  <img src="https://img.shields.io/badge/runs-in%20your%20browser-666666?labelColor=333333" alt="runs in your browser" />
</p>

---

**give a new strategy 1% of the fund. it earns the rest.**

- **start small** — a strategy nobody has heard of begins with 1% of a shared fund. the manager never holds the money.
- **earn the limit** — every hour a check scores it against a plain full range position in the same pool. beat it and make money: the limit grows, up to 50x. fall behind: it shrinks and money is pulled back.
- **real v4 positions** — strategies place real ranges and swap in a real pool, so they earn real fees. up to five run at once, each in its own slot.
- **a fence around every strategy** — the pool must stay within 1% of an outside price feed, a strategy can lose at most 2% of its money a period, and the whole fund at most 0.005% a day. [the fence →](#the-fence)
- **always able to leave** — depositors withdraw both tokens in kind at any time, with no price feed needed, even in price protection.
- **any strategy** — presets (adaptive, held band, your own ranges) or any contract that follows the interface.
- **tested against real data** — pass rules written before the runs, real recorded days, 179 days of a real USDC/USDT pool. [simulations →](#simulations)
- **one thin hook** — `beforeSwap`, `afterSwap`, `beforeDonate`, calling four modules. 20,369 bytes of the 24,576 byte limit.

---

## How it works

### The whole system

![the whole system](docs/img/system.png)

**which is which**
- **1 money in** — depositors put both tokens into the fund (the green reserve) and get units of it.
- **2 add a strategy** — a manager sends a strategy contract in and posts a safety deposit. it gets a slot at 1%.
- **3 it acts** — the strategy contracts (right) place ranges and swap, only inside a session the hook opens.
- **4 the hourly check** — anyone can run it, and earns a small cut of the fees.
- **5 the limit moves** — the check's result grows or shrinks the strategy's share of the fund.
- **6 anyone can leave** — depositors exit in kind, any time.
- **the hook (blue box)** — holds the reserve and the slots, the fence, and the check. four modules share one storage: books (depositors), sleeves (strategy slots), score (the check), outside (lending idle money).
- **the pool, the feed, traders (right)** — a real v4 pool (tETH / tUSDC) where traders swap; a price feed the pool is held to.

### The fund

![the fund](docs/img/fund.png)

**which is which**
- **A the reserve** — a full range position across every price. it always earns fees and is about 97% of the fund.
- **B S1** — a strategy that beat the reserve: its limit has grown (3% here, illustrative).
- **C S2** — a new strategy: it starts at 1%.
- **D S3** — a strategy that fell behind: its limit shrank (0.3%) and money went back to the reserve.
- **E free slots** — there are five slots in all; any can be empty.
- **F strategy contracts** — they place ranges and swap in the pool. they never hold the money.

a strategy's limit is 1% of the fund × its record. the record moves every hour.

### The hourly check

**which is which**
- **A measure** — the strategy's result in the pool, with the price move taken out.
- **B compare** — against a full range twin opened at the same moment. only beating it, and making money, counts.
- **C move the limit** — the record rises if it is ahead (capped at 50x) and falls if it is behind. a lucky period is clipped.
- **D pay** — 10% of a real gain is a fee. it vests over 21 days and is burned if the record drops.
- **E the formula** — `x = min(h - h_full, max(h, 0))`; `record = record × (1 + x / 0.5%)`, never above 50x; `limit = 1% × record`.

### The fence

![the fence](docs/img/fence.png)

**which is which**
- **A** — while a strategy acts, the pool must be within 1% of the outside price feed, or the call reverts.
- **B** — it can lose at most 2% of its own money in a period.
- **C** — the whole fund can lose at most 0.005% a day to strategy runs.
- **D** — one strategy's size is capped so a 20% price jump costs the fund at most 0.05% more.
- **E always open** — depositors exit in kind, with no price feed, even in price protection.
- **F price protection** — a feed older than 2 hours is *degraded* (strategies pause, exits work); an hour more is *frozen* (no new sessions, anyone can pull ranges, withdrawals work).

### Ticks and sleeves

![ticks and sleeves](docs/img/ticks.png)

one illustrative price path. a tick is 0.01% of price; a range earns fees only while the price is inside it.

**which is which**
- **green box** — the reserve: every tick, always earning.
- **yellow band S2** — a static band, tick -20 to +20, never moved.
- **orange boxes S1** — a recentring band, pulled and re-added each time the price drifts.
- **blue line, red dots** — the pool's tick; red dots are where the price is outside S2.
- **1 to 4** — inside both, S2 left behind (all USDC), back inside, below S2 (all ETH). **5** the end.
- **right panels** — what one range holds (all ETH below, a mix inside, all USDC above), and the liquidity a swap sees at phase 2.
- **bottom strip** — what the hook does each time the tick moves.

### How it compares

![how trust works today and here](docs/img/compare.png)

| | managed vault (e.g. arrakis) | curated vault (e.g. morpho) | canary |
|---|---|---|---|
| day one | the whole vault | up to a cap set by hand | 1% of the fund |
| who sets the limit | the vault owner | the curator | the hook, from pool data |
| what you trust | the audit and the brand | the curator's reputation | nobody: it starts at 1% |
| when it goes wrong | you learn after the fact | exposure can drift past a cap | its limit shrinks, you can leave |

simplified from the arrakis and morpho docs and a uniswap governance rfc on hook curation. the curves in the picture are illustrative.

---

## Simulations

all of these run offline, with no chain. the website shows them at `/evidence` and `/replay`. the data is in [`app/src/evidence/`](app/src/evidence/) and [`app/public/data/`](app/public/data/); the code is in [`test/evidence/`](test/evidence/) and [`research/stable-v2/`](research/stable-v2/).

### Ten rules, written before the runs

![ten rules, four versions of the score](docs/img/sim-rules.png)

20 recorded ETH days, 80 scoring periods. the rules were written first ([`test/evidence/PREREG.md`](test/evidence/PREREG.md)). our first score failed four of ten, so we changed it.

**which is which**
- **A the rules** — a good score must not get these wrong: a copy of the reserve must not grow (P1), an invented edge must get in (P3, W2), parked money must not gain (W4, R1), a bad start must not pay (W3).
- **B the four versions** — the first score fails 4, a stricter try fails 1, "reserve only" fails 1 (a rough market), and the last fails none.
- **C the version in the contract** — "reserve, paid". its number matched the tested formula in all 2,765 scored periods (largest gap 0).

reproduce: `python3 test/evidence/run.py`.

### One real ETH day

![one real ETH day](docs/img/sim-eth-day.png)

**which is which**
- **A** — every strategy starts at 1.00% of the fund.
- **B** — the hour the limits dropped. a check ran and found every strategy behind the reserve.
- **C** — where each ended: adaptive 0.61%, recentre 0.86%, passive rebalance 0.81%. ETH rose 2.5% and none beat the reserve, so every limit fell. that is the rule working.

### Seven real strategies

![seven real strategies on 20 recorded days](docs/img/sim-strategies.png)

**which is which**
- **A the reserve** — the zero line.
- **B the seven real strategies** — each bar is how far its money ended behind the reserve, from 3.1% to 7.7%.
- **C the invented edge** — a gain put in on purpose. it gets in, so the score responds to real gains.

### A held band on real swaps

![a held band on 179 real days](docs/img/sim-pegged.png)

179 days of a real USDC/USDT v4 pool (1 bp), the contract's score applied offline in six hour periods to one range opened once and never moved. try other widths at `/replay`.

**which is which**
- **A the start** — a record of 1.0.
- **B the lines** — ±20 bp ends at 1.27x, ±10 bp at 1.03x, a tight ±5 bp falls to 0.73x.
- **C every width** — from ±2 bp (0.47x) to ±50 bp (1.27x). the record peaks at ±30 bp (1.29x).

one pool and nine widths from a small grid, so the best of them is probably overstated until a second pool agrees. a three-layer ladder looked better until a fee double-count was found; corrected it earns the same as one band ([`docs/STABLE_LADDER.md`](docs/STABLE_LADDER.md)).

### Following a curator: Canary against full capital

Two panels from the Python replay ([`research/lab/real/three_line.py`](research/lab/real/three_line.py), full four-panel chart in [`research/CANARY_THREE_LINE.png`](research/CANARY_THREE_LINE.png)). Same real v4 ETH/USDC 0.05% pool, same 180 days of swaps (ETH 2129 to 1817), the value of 100 deposited. **Which is which:** the **dashed blue** line is a passive full range LP, the **orange** line gives 100% of the capital to the curator, the **green** line is Canary (the curator starts at 1% and earns the rest).

<table>
  <tr>
    <td width="50%"><img src="docs/img/py-rugger.png" alt="Python replay: a curator that is adaptive, then loses 25% on day 40" /></td>
    <td width="50%"><img src="docs/img/py-sleeper.png" alt="Python replay: a synthetic sleeper that earns trust, then loses 50%" /></td>
  </tr>
  <tr>
    <td><b>Rugger</b> — adaptive, then a 25% loss on day 40. Full capital ends at -40%. Canary ends at -6.5%, the same as passive, because it never gave the curator more than its 1% start.</td>
    <td><b>Sleeper</b> (a synthetic stress test, not data) — earns trust for 60 days, then loses 50% in a day. Full capital ends at -33%. Canary ends at -14.8%: the worst case, because the sleeper had earned a bigger limit first.</td>
  </tr>
</table>

| Curator | Full capital | Canary | Passive |
|---|---|---|---|
| Volatility-adaptive | -19.8% | -6.5% | -6.5% |
| Re-centre at ±2% | -68.4% | -6.5% | -6.5% |
| Rugger (25% loss on day 40) | -39.8% | -6.5% | -6.5% |
| Sleeper (synthetic) | -33.1% | -14.8% | -6.5% |

This replay is an earlier version of the rule (start 1%, cap 20x, freeze after a one-day loss over 10%), and the strategies, fees and costs are modelled. The score in the contract today caps at 50x.

### A sudden 20% price jump

![a sudden 20% price jump](docs/img/sim-jump.png)

**which is which**
- **A the strategy** — at ten times its starting record, filled to the crash limit in a narrow range. it holds 9.9% of the fund.
- **B price down 20%** — an extra change of -0.0027% for the fund.
- **C price up 20%** — an extra cost of 0.0066% at most. the contract's model caps it at 0.05%.

### A manager who only loses by trading

![a manager who only loses by trading](docs/img/sim-bad-manager.png)

**which is which**
- **A 50 periods** — trading back and forth: the fund lost 0.0045%, against 0.33% without the limits.
- **B close and reopen 20 times** — 0.005% against 0.076%. starting over does not reset the fund's daily limit.

local test: [`test/RepeatedLoss.t.sol`](test/RepeatedLoss.t.sol).

### The margin gate

![the margin gate on 20 recorded days](docs/img/sim-margin.png)

a strategy must show, hour by hour, that the pool pays for the risk it takes. a day passes at 1 or less.

**which is which**
- **A each column** — one recorded day. the red dot is the earlier screen's value, the green or orange dot the hook's own gate.
- **B the gate** — the dashed line at 1. the earlier screen would have refused all 20 days; the hook's gate refused 13 (orange dots).

### Why five slots

![the gas of the hourly check](docs/img/sim-gas.png)

**which is which**
- **A one range each** — 0.60M gas with one strategy, 1.58M with five.
- **B six ranges each** — the most allowed: 1.07M with one, 4.13M with five.

five is a safety cap, not a tuned optimum. it is one constant, `MAX_LIVE`. measured in [`test/Gas.t.sol`](test/Gas.t.sol).

---

## Tests

```bash
env -u LAB_FORK_URL forge test --no-match-contract StrategyLab --gas-limit 18446744073709551615 --memory-limit 4294967296
```

- **476 tests in 64 suites.**
- **six invariants** ([`test/InvariantLimits.t.sol`](test/InvariantLimits.t.sol)), checked after every step of a random walk of depositors, curators, traders and keepers: a record stays within its cap, slot and range counts hold, units never exceed supply, nobody loses because someone else deposits or leaves, the hook stays solvent, and everyone can always exit. a guard test fails if the walk never gets anywhere.
- **fuzz tests** at 20,000 runs each (`--fuzz-runs 20000`).
- **fork tests** against copies of mainnet contracts (needs an archive rpc): `LAB_FORK_URL=<rpc> forge test --match-path 'test/{integrations/*.t.sol,lab/LabAaveFork.t.sol}' -j 1`.

## Run it

**try it now:** [tofunmi1.github.io/canary](https://tofunmi1.github.io/canary/). the test chain runs inside your browser tab (the real contracts on an in-page EVM), so there is nothing to install. it opens with five strategies already running. the footer has "Reset the chain" and "Start with no strategies".

to run it yourself you need [foundry](https://getfoundry.sh), node and python 3.

```bash
forge build
cd app && npm install
npm run dev                  # the website, with the in-browser chain
node sandbox/test.mjs        # checks the in-browser chain (add `empty` for the empty start)
npm run sandbox && npm run seed   # rebuild its saved starting points after the contracts change
cd .. && app/local.sh        # optional: a real local anvil chain instead. open any page with ?chain=anvil
```

| page | what it shows |
|---|---|
| `/` | the idea, eight real ETH days (five range days, three trend days) run through the real contracts, two real records, what the contracts do and don't stop (no chain needed) |
| `/try` | the test page: add a strategy, let it trade, check it, then run a bad manager |
| `/evidence` | the pass rules, the real ETH/USDC market live from mainnet (reads a public node), the seven real strategies, the 20% jump, the margin gate, tests and gas |
| `/replay` | pick a band width and replay it on 179 real days (no chain needed) |
| `/earn` `/portfolio` `/strategies` `/manage` `/house` | join the fund or pick your own range, see what an account has, send a strategy in, test controls |

## Files

every file that matters, and what it does. the four modules share one storage and are reached by the hook with `delegatecall`.

### Contracts: `src/`

| file | what it does |
|---|---|
| [`CanaryHook.sol`](src/CanaryHook.sol) | the hook. a thin front: `beforeSwap`, `afterSwap`, `beforeDonate`, the unlock callback that routes every money action, the optional dynamic fee, and the automatic run after a swap. everything else it hands to the four modules |
| [`CanaryBase.sol`](src/CanaryBase.sol) | the storage and shared logic all four modules sit on: positions, the two limits on what a strategy may hold (the wealth cap and the stress cap), the benchmark return, the price feed read and the Normal / Degraded / Frozen mode |
| [`LogicBooks.sol`](src/LogicBooks.sol) | depositors: the first deposit, proportional deposits, in-kind exits, and refilling the reserve with loose cash |
| [`LogicSleeves.sol`](src/LogicSleeves.sol) | strategy slots (a slot is called a sleeve): opening and funding one, the session a strategy acts in and the checks that end it, the daily loss limit, bonds, release, the automatic run rules, and the pool's price history (the margin) |
| [`LogicScore.sol`](src/LogicScore.sol) | the hourly check: scoring a sleeve against the full range twin, moving its record, fees and their clawback, stopping and closing a sleeve |
| [`LogicOutside.sol`](src/LogicOutside.sol) | money lent out of the pool into approved vaults, and bringing it back |

### Libraries: `src/lib/`

| file | what it does |
|---|---|
| [`Wealth.sol`](src/lib/Wealth.sol) | the record's growth rule: how an hour's excess moves it, clipped on the loss side, capped at 50x |
| [`Score.sol`](src/lib/Score.sol) | the score maths: return with the price move taken out, excess over the benchmark, value of a range |
| [`Modes.sol`](src/lib/Modes.sol) | the Normal / Degraded / Frozen state machine for a stale or distant price feed |
| [`Margin.sol`](src/lib/Margin.sol) | the participation margin: whether the pool's fees can pay for its volatility, kept in a small ring of samples |
| [`Liq.sol`](src/lib/Liq.sol) | how much liquidity a pair of token amounts buys over a range |
| [`Types.sol`](src/lib/Types.sol) | the structs, enums and errors the modules share |
| [`TransientSwapFrame.sol`](src/lib/TransientSwapFrame.sol) | transient-storage frames that carry state from `beforeSwap` to `afterSwap` |

### Strategies and wrappers: `src/periphery/`

| file | what it does |
|---|---|
| [`GenericStrategy.sol`](src/periphery/GenericStrategy.sol) | one contract for the usual liquidity strategies (held band, recentring and so on), set by four choices |
| [`AdaptiveMarketMaker.sol`](src/periphery/AdaptiveMarketMaker.sol) | a market maker in five ranges. an example of what a sleeve can do with ticks, not claimed to make money |
| [`StableBand.sol`](src/periphery/StableBand.sol) | one static band, held. the shape that did best on the pegged pair replay ([notes](docs/STABLE_BAND.md)) |
| [`StableLadder.sol`](src/periphery/StableLadder.sol) | the same band in three layers ([why it does not beat the single band](docs/STABLE_LADDER.md)) |
| [`BatchStrategy.sol`](src/periphery/BatchStrategy.sol) | for a manager who just wants to send a list of moves |
| [`wrappers/`](src/periphery/wrappers/) | receipts for money held outside the pool: [`AaveLoopShares`](src/periphery/wrappers/AaveLoopShares.sol), [`PairShares`](src/periphery/wrappers/PairShares.sol) (the base), [`PayoffShares`](src/periphery/wrappers/PayoffShares.sol), [`V3RangeShares`](src/periphery/wrappers/V3RangeShares.sol), and [`PriceBand`](src/periphery/wrappers/PriceBand.sol), which refuses when that pool is away from the feed |

### Price feed and interfaces

| file | what it does |
|---|---|
| [`oracle/ChainlinkRefOracle.sol`](src/oracle/ChainlinkRefOracle.sol) | reads a Chainlink feed and turns it into the pool's price format |
| [`interfaces/ICanary.sol`](src/interfaces/ICanary.sol) | the whole outside surface of the hook in one place |
| [`interfaces/ICanaryStrategy.sol`](src/interfaces/ICanaryStrategy.sol) | what a strategy contract must implement. it is called inside a session and may call `hook.lp` and `hook.swap` |
| [`interfaces/IRefOracle.sol`](src/interfaces/IRefOracle.sol) | where the reference price comes from, so the feed can be swapped |
| [`interfaces/IVault.sol`](src/interfaces/IVault.sol) | the three ERC-4626 calls used for lent-out money |
| [`interfaces/ICanaryHook.sol`](src/interfaces/ICanaryHook.sol) | types the libraries need |

### Scripts: `script/`

| file | what it does |
|---|---|
| [`Deploy.s.sol`](script/Deploy.s.sol) | mines a hook address with the right permission bits and prints it, deploys only when told to |
| [`Local.s.sol`](script/Local.s.sol) | sets up everything the website needs on a fresh local chain (run by `app/local.sh`) |
| [`lib/`](script/lib/) | [`HookMiner.sol`](script/lib/HookMiner.sol) finds the address, [`Presets.sol`](script/lib/Presets.sol) and [`StrategyPresets.sol`](script/lib/StrategyPresets.sol) hold the settings |
| [`local/`](script/local/) | the swap and position contracts for the local chain only |

### Tests: `test/`

| file | what it does |
|---|---|
| [`InvariantLimits.t.sol`](test/InvariantLimits.t.sol) | the six invariants, checked after every step of a random walk |
| [`Score.t.sol`](test/Score.t.sol), [`Wealth.t.sol`](test/Wealth.t.sol), [`Scored.t.sol`](test/Scored.t.sol), [`Scoring.t.sol`](test/Scoring.t.sol), [`ReserveScore.t.sol`](test/ReserveScore.t.sol) | the score and the record |
| [`Session.t.sol`](test/Session.t.sol), [`RepeatedLoss.t.sol`](test/RepeatedLoss.t.sol), [`PositionCap.t.sol`](test/PositionCap.t.sol) | the fence: session checks, the daily loss limit, the stress cap |
| [`Books.t.sol`](test/Books.t.sol), [`Modes.t.sol`](test/Modes.t.sol), [`Margin.t.sol`](test/Margin.t.sol), [`MarginGate.t.sol`](test/MarginGate.t.sol) | depositors and exits, the price modes, the margin gate |
| [`Gas.t.sol`](test/Gas.t.sol) | the gas of the hourly check, which is why there are five slots |
| [`ChainlinkRefOracle.t.sol`](test/ChainlinkRefOracle.t.sol) | the feed reader |
| [`integrations/`](test/integrations/) | fork tests against real mainnet contracts, including the real Chainlink feed ([`CanaryFork.t.sol`](test/integrations/CanaryFork.t.sol)) |
| [`evidence/`](test/evidence/) | the pass rules written before the runs ([`PREREG.md`](test/evidence/PREREG.md)) and the crash tests |
| [`lab/`](test/lab/) | the strategy lab: recorded market days and venues to test strategies on ([`README.md`](test/lab/README.md)) |
| [`Fixture.sol`](test/Fixture.sol), [`helpers/`](test/helpers/) | shared test setup |

### The website: `app/`

| file | what it does |
|---|---|
| [`src/main.tsx`](app/src/main.tsx) | the pages, the menu and the footer (with "Reset the chain") |
| [`src/router.ts`](app/src/router.ts) | the router, which also works when the site lives under a folder (GitHub Pages) |
| [`src/landing/`](app/src/landing/) | the front page ([`Landing.tsx`](app/src/landing/Landing.tsx)), the real-day backtest ([`DayTape.tsx`](app/src/landing/DayTape.tsx)), [`Evidence.tsx`](app/src/landing/Evidence.tsx), [`Replay.tsx`](app/src/landing/Replay.tsx) and the live mainnet market ([`LiveMarket.tsx`](app/src/landing/LiveMarket.tsx)) |
| [`src/story/`](app/src/story/) | the test page: [`TestLab.tsx`](app/src/story/TestLab.tsx) (run every strategy through the same market and rank them), [`Story.tsx`](app/src/story/Story.tsx) (add one, trade, check), and [`Proof.tsx`](app/src/story/Proof.tsx) (the bad manager) |
| [`src/pages/`](app/src/pages/) | [`Strategies`](app/src/pages/Strategies.tsx), [`Strategy`](app/src/pages/Strategy.tsx), [`Manage`](app/src/pages/Manage.tsx), [`NewStrategy`](app/src/pages/NewStrategy.tsx), [`Earn`](app/src/pages/Earn.tsx), [`Portfolio`](app/src/pages/Portfolio.tsx), [`House`](app/src/pages/House.tsx), [`Chart`](app/src/pages/Chart.tsx) |
| [`src/chain/`](app/src/chain/) | reading and writing the chain: [`core.ts`](app/src/chain/core.ts) (the connection), [`state.ts`](app/src/chain/state.ts) (the current state), [`history.ts`](app/src/chain/history.ts) (what happened, from events), [`words.ts`](app/src/chain/words.ts) (errors in plain words) |
| [`src/live/`](app/src/live/) | the shared live state ([`app.tsx`](app/src/live/app.tsx)), the transaction dialog ([`TxPanel.tsx`](app/src/live/TxPanel.tsx)) and the test market ([`market.ts`](app/src/live/market.ts)) |
| [`src/sandbox/`](app/src/sandbox/) | the in-browser chain: [`engine.ts`](app/src/sandbox/engine.ts) (the EVM and its clock), [`worker.ts`](app/src/sandbox/worker.ts) (runs it off the main thread), [`provider.ts`](app/src/sandbox/provider.ts) (the page's side) |
| [`sandbox/build.mjs`](app/sandbox/build.mjs) | replays the recorded setup once and saves the empty starting point as files |
| [`sandbox/seed.mjs`](app/sandbox/seed.mjs) | builds the default start from it: opens five strategies and starts their records |
| [`sandbox/test.mjs`](app/sandbox/test.mjs) | checks the in-browser chain from Node |
| [`public/data/`](app/public/data/) | the recorded days, the records and the saved chain states the site loads |
| [`local.sh`](app/local.sh) | optional: a real local chain plus the website |

### Research: `research/`

the replays and experiments behind the numbers above, such as [`research/lab/real/three_line.py`](research/lab/real/three_line.py) and the pegged pair replay. nothing here is needed to run the contracts or the site.

## Docs

| file | what it is |
|---|---|
| [`RUN.md`](docs/RUN.md) | how to run the contracts and tests |
| [`ARCHITECTURE.md`](docs/ARCHITECTURE.md) | the design, how it fits together, and the known weak spots |
| [`STRATEGIES.md`](docs/STRATEGIES.md) | what strategies can run and what to try next |
| [`STABLE_BAND.md`](docs/STABLE_BAND.md), [`STABLE_LADDER.md`](docs/STABLE_LADDER.md), [`WIDE_BAND.md`](docs/WIDE_BAND.md) | the held band on a pegged pair, why the ladder does not beat it, and the band run wide |
| [`DESIGN_LIMITS_AND_LOSSES.md`](docs/DESIGN_LIMITS_AND_LOSSES.md) | the repeated-loss fix and per-fund limits |
| [`FRONTEND.md`](docs/FRONTEND.md) | how each page should look |
| [`LENDING.md`](docs/LENDING.md), [`DELAYED.md`](docs/DELAYED.md) | what lending can earn, and a design for delayed withdrawals (not built) |
| [`img/`](docs/img/) | the pictures in this readme, as png and editable excalidraw |
| [pass rules](test/evidence/PREREG.md) | the score's pass rules, written before the runs |

## Partner integrations

none built as a partner track. what touches outside protocols, and where:

- **uniswap v4** — the hook itself: `src/CanaryHook.sol` and the four modules, built on `lib/v4-core`.
- **chainlink price feed reader** — `src/oracle/ChainlinkRefOracle.sol`, unit tested in `test/ChainlinkRefOracle.t.sol` and checked against the real feed on a fork (`test/integrations/CanaryFork.t.sol`). the local chain uses a test feed.
- **aave looped shares** — `src/periphery/wrappers/AaveLoopShares.sol`, tested only against a mainnet fork. not part of the site.

## Known limits

- the score was designed after seeing earlier failures and is untested where choosing a range beats the reserve.
- anyone can open a strategy with any code; a manager can swap the code and keep the record (a `StrategySet` event names both addresses).
- one strategy can use up the fund's daily loss limit.
- no public deployment yet. the website's swap and position contracts (`script/local/`) are for the local chain only.
- more: "known weak spots" in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

next: a public test network, and testing the score on pools where choosing a range beats the reserve.

## Development

```
src/        the hook, its four modules, strategies, outside wrappers
test/       unit, fuzz and invariant tests; evidence/ the pre written score and crash tests; lab/ recorded market days
app/        the website
script/     deploy, and the local chain setup
research/   the replays and experiments behind the numbers above
docs/       run notes, architecture, strategy notes, and img/ (every picture above, as png and editable excalidraw)
```

all code in `src/`, `test/`, `script/` and `app/` was written for this project. new code uses solidity 0.8.38.

## Thanks

built on [uniswap v4-core](https://github.com/Uniswap/v4-core) and [forge-std](https://github.com/foundry-rs/forge-std), with [foundry](https://getfoundry.sh). formulas for ranges and fee growth are the published uniswap v3/v4 maths, written out again here (for example `src/lib/Liq.sol`).
