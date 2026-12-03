# Canary

**A Uniswap v4 hook where new strategies try with a little money, inside limits, while they build a record.**

Depositors share one fund that provides liquidity to one pool. Anyone can plug in a strategy contract. It starts with a
small share of the fund (1% in the deploy preset), may only place ranges and swap in that pool, and a periodic check
moves how much it may use.

Not audited. Local test chain only. **No strategy has been shown to make money, and Canary doesnt claim to find
winners** (see "What the tests say").

## Try it
Needs [Foundry](https://getfoundry.sh), Node and Python 3.
```bash
forge build
cd app && npm install && cd ..
app/local.sh                 # fresh local chain + website. ctrl-c stops both
```
* `/` the whole idea on one page (works with no chain)
* `/try` the test page: add a strategy, let it trade, check it, then run a bad manager
* `/evidence` test results (no chain needed)
* more pages and the test controls: [`docs/RUN.md`](docs/RUN.md).

## How it works
| | |
|---|---|
| The fund | a full range reserve plus up to 5 strategy slots (shared by all funds in one deployment) |
| A strategy | any contract. the hook calls it inside a session; it may add/remove ranges and swap, nothing else |
| A check | anyone can run it. scores each running strategy and moves its limit |
| Limits per run | spends only its own money, pool within 1% of the feed, 2% of its money per period |
| Fund limits | positions capped by a 20% price gap model; 0.005% of the fund per day lost to runs |
| Depositors | deposit and withdraw both tokens at any time. withdrawing works under price protection |

Hook flags: `beforeSwap`, `afterSwap`, `beforeDonate`. Concentrated ranges and per range fee growth are used both for
the strategies and for the ranges they are compared with. Details: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## What the tests say
Rules written before running: [`test/evidence/PREREG.md`](test/evidence/PREREG.md). Run: `test/evidence/run.py`.
20 recorded USDC/ETH days, 80 scoring periods, strategies held at about 1% of the fund.

| rule | old score | own first move | reserve only | reserve, paid (now in the contract) |
|---|---|---|---|---|
| a copy of the reserve keeps its record | **fail** | pass | pass | pass |
| a never moved range doesnt grow | pass | pass | pass | pass |
| an invented edge from managing gets in | **fail** | pass | pass | pass |
| nothing behind the reserve ends large | pass | pass | pass | pass |
| a useless start then a switch buys nothing | pass | pass | pass | pass |
| an invented edge from choosing a range gets in | **fail** | **fail** | pass | pass |
| a bad start doesnt pay | pass | pass | pass | pass |
| parked money ends 1.25 or less (added later) | pass | pass | pass | pass |
| rough market: parked money ends 1.25 or less | pass | pass | **fail** (up to 5.6) | pass |
| rough market: a reserve copy keeps its record | **fail** | pass | pass | pass |

"reserve, paid": `x = min(h - h_full, max(h, 0))`, **in the contract since 2026-12-01** (the contract's own number matched the tested formula in all 2,765 scored periods). Read its pass with care: it was
designed after seeing the earlier failures, the two edge tests favour it by design, pools where choosing a range beats
the reserve are untested, and in the roughest market nothing grows. All seven real strategies ended 3% to 8% behind the
reserve under every score.

* **Sudden 20% move:** a strategy at 10x its starting record, filled to the crash limit in a narrow range, cost the fund
  at most 0.0066% extra.
* **A manager who only loses by trading:** the fund lost 0.0045% instead of 0.33% over 50 periods, and 0.005% instead of
  0.076% when closing and reopening 20 times (local test, `test/RepeatedLoss.t.sol`).

## What it doesnt do yet
* the new score was designed after seeing earlier failures and is untested where choosing a range beats the reserve; a held mix of narrower ranges that beats the reserve now grows with no management; a late price feed can let more through the daily loss limit (not measured)
* anyone can open a strategy with any code; a manager can swap the code and keep the record (the swap is now visible:
  a `StrategySet` event names both addresses, but the record stays)
* one strategy can use up the fund's daily loss limit
* no public deployment; the website's swap and position contracts (`script/local/`) are for the local chain only
* more: "Known weak spots" in `docs/ARCHITECTURE.md`

## Layout
```
src/        the hook, its four modules, strategies, outside wrappers
test/       unit, fuzz and invariant tests; evidence/ the pre written score and crash tests; lab/ recorded market days
app/        the website
script/     deploy, and the local chain setup
docs/       start with RUN.md
```
Tests: `env -u LAB_FORK_URL forge test --no-match-contract StrategyLab --gas-limit 18446744073709551615 --memory-limit 4294967296`.
Against copies of mainnet contracts (needs an archive RPC; the daily loss limit is off in them):
`LAB_FORK_URL=<rpc> forge test --match-path 'test/{integrations/*.t.sol,lab/LabAaveFork.t.sol}' -j 1`.
New code uses Solidity 0.8.38.
