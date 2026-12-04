# Canary

<p align="center">
  <img src="docs/img/logo.png" alt="canary" width="220" />
</p>

<p align="center">
  <a href="#how-it-works">how it works</a> · <a href="#simulations">simulations</a> · <a href="#tests">tests</a> · <a href="#run-it">run it</a> · <a href="#docs">docs</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/uniswap-v4%20hook-666666?labelColor=333333" alt="uniswap v4 hook" />
  <img src="https://img.shields.io/badge/tests-476%20passing-666666?labelColor=333333" alt="476 tests passing" />
  <img src="https://img.shields.io/badge/solidity-0.8.38-666666?labelColor=333333" alt="solidity 0.8.38" />
  <img src="https://img.shields.io/badge/hook%20size-20.4%20KB%20of%2024.6-666666?labelColor=333333" alt="hook size" />
  <img src="https://img.shields.io/badge/runs%20on-local%20test%20chain-666666?labelColor=333333" alt="local test chain" />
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

each part below has its own picture and a **which is which** list: the letters (or numbers) in the picture match the list under it. every picture is an editable excalidraw file in [`docs/img/`](docs/img/).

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

needs [foundry](https://getfoundry.sh), node and python 3.

```bash
forge build
cd app && npm install && cd ..
app/local.sh                 # fresh local chain + website. ctrl-c stops both
```

| page | what it shows |
|---|---|
| `/` | the idea, eight real ETH days (five range days, three trend days) run through the real contracts, two real records, what the contracts do and don't stop (no chain needed) |
| `/try` | the test page: add a strategy, let it trade, check it, then run a bad manager |
| `/evidence` | the pass rules, the real ETH/USDC market live from mainnet (reads a public node), the seven real strategies, the 20% jump, the margin gate, tests and gas |
| `/replay` | pick a band width and replay it on 179 real days (no chain needed) |
| `/earn` `/portfolio` `/strategies` `/manage` `/house` | join the fund or pick your own range, see what an account has, send a strategy in, test controls |

## Docs

[run notes](docs/RUN.md) · [architecture](docs/ARCHITECTURE.md) · [stable band](docs/STABLE_BAND.md) · [stable ladder finding](docs/STABLE_LADDER.md) · [pass rules](test/evidence/PREREG.md)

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
docs/       run notes, architecture, and img/ (every picture above, as png and editable excalidraw)
```

all code in `src/`, `test/`, `script/` and `app/` was written for this project. new code uses solidity 0.8.38.

## Thanks

built on [uniswap v4-core](https://github.com/Uniswap/v4-core) and [forge-std](https://github.com/foundry-rs/forge-std), with [foundry](https://getfoundry.sh). formulas for ranges and fee growth are the published uniswap v3/v4 maths, written out again here (for example `src/lib/Liq.sol`).
