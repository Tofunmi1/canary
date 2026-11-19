# Canary research round 2 (2026-11-18)

> **Round 4 (2026-11-19, bottom of this file) supersedes these claims:** (1) the "hedged winners" counted in sections 1 and 2 and Round 3 were scored against the full-range twin only; against the full rule the winner count falls from 81 to 1 of 440 candidate runs, and most of the old edge is the opening range, not management. (2) "kappa 200 holds 1/M at every M" holds only for a score clipped below at -b; unclipped it fails once the pool-window set includes gap days. (3) The loss-floor claim holds only with the capital-coupled evidence update specified in Round 4. (4) "static-range promotion on WBTC pools" is dropped: under the full rule a static range cannot win.

Research phase. Nothing here is built into `canary/` and nothing is committed. Scripts are in `research/lab/real/pools/`
(`windows.py`, `fwer.py`, `feebudget.py`, `stopsweep.py`, `flow.py`, `judge.py` with the new `ORCFEE` gate). Summaries are `sum_*_{s5,bull,gap}.json`.
All pools are Uniswap v4 mainnet, rebuilt on exact liquidity (reconstructed input within 0.3% of actual), marked to Binance 1-second closes.

Three non-overlapping 181-day windows now exist for the 0.3% pools:

| window | dates | ETH price | BTC | label |
|---|---|---|---|---|
| bull | 2025-04-30 to 2025-10-26 | 1,800 to 4,165 | up | rising |
| gap | 2025-10-27 to 2026-04-26 | 4,163 to 2,315 | down | crash |
| main | 2026-05-20 to 2026-11-16 | 2,132 to 1,821 | flat/down | falling |

## 1. Do the winners survive other market regimes?

Winner = hedged excess over the full-range twin, truth APR > 0 with t >= 2. Dual = winner and raw (unhedged) return not more than 2% APR behind the twin. Oracle = the on-chain judge (0.5%/1h feed) also calls it a winner.

| pool | rising: hedged / dual / oracle | crash | falling |
|---|---|---|---|
| WBTC/USDC 0.3% | 11 / 5 / 10 | 7 / 1 / 4 | 10 / 7 / 8 |
| WBTC/USDT 0.3% | 12 / 5 / 8 | 8 / 3 / 4 | 8 / 4 / 3 |
| ETH/USDC 0.3% | 0 / 0 / 0 | 6 / 4 / 3 | 4 / 1 / 1 |
| ETH/LINK 0.3% | 0 / 0 / 0 (twin -17% APR) | 14 / 8 / 12 | 12 / 3 / 4 |
| USDC/cbBTC 0.3% | 4 / 4 / 4 (thin pool) | invalid run, excluded | 13 / 5 / 10 |
| ETH/USDT 0.3% | 0 | 0 | 0 |
| all (20 candidates per pool-window) | 27 / 14 / 22 | 35 / 16 / 23 | 47 / 20 / 26 |

Findings:
- **WBTC/USDC and WBTC/USDT have winners in every window** (hedged 7 to 12, dual-gate 1 to 7). These are the robust pools.
- **ETH/USDC and ETH/LINK have winners only when ETH falls** (crash and falling), none when it rises. Expect an empty candidate pool in a strong rally.
- **ETH/USDT 0.3% has no winners in any window**: the no-winner call is robust, not a window artefact.
- **USDC/cbBTC is thin** (the rising-window record is 120 KB of swaps) and regime-dependent; do not rely on it.
- **Excluded run**: USDC/cbBTC crash window. One swap pushed the pool through an empty price range (price 6.5e6 for 8 blocks, then back); marking a hedge at that price gives an excess of -31,416. The record is real, the score is an artefact. The hook's MAX_DEV guard blocks actions in exactly that state; the replay does not model it.
- Dual-gate winners are 0 to 8 per pool-window: in a crash the raw-return condition removes most hedged winners (WBTC/USDC 7 to 1).

## 2. Many candidates, many pools: false promotions

Setup (`fwer.py`): per pool-window take each strategy's daily excess series from the oracle judge, remove its mean (so E[x] = 0), resample the same days for all strategies in the pool (keeps correlation and skew), run the hook's rule `W <- W * max(0, 1 + kappa x)` with a single bet size kappa = 1/b, count strategies whose wealth ever reaches M. 12 clean pool-windows x 20 candidates = 240 candidate-windows; 105 true winners.

| kappa (b) | M | false hits (of 240) | per candidate | bound 1/M | P(any in a pool of 20) | true winners promoted within 181 days | median day |
|---|---|---|---|---|---|---|---|
| 100 (1.0%) | 20 | 1.3 | 0.5% | 5% | 0.08 | 9 of 105 (9%) | 163 |
| **200 (0.5%)** | 20 | 4.8 | 2.0% | 5% | 0.24 | 42 (40%) | 127 |
| **200 (0.5%)** | 50 | 1.8 | 0.7% | 2% | 0.10 | 26 (25%) | 150 |
| **200 (0.5%)** | 100 | 0.9 | 0.36% | 1% | 0.05 | 18 (17%) | 163 |
| 200 (0.5%) | 200 | 0.4 | 0.18% | 0.5% | 0.03 | 13 (12%) | 172 |
| 500 (0.2%) | 20 | 15.0 | 6.2% | 5% | 0.53 | 60 (57%) | 57 |
| 500 (0.2%) | 100 | 4.4 | 1.9% | 1% | 0.23 | 43 (41%) | 103 |
| 500 (0.2%) | 1000 | 0.8 | 0.34% | 0.1% | 0.05 | 33 (31%) | 132 |

Findings:
- **The 1/M bound holds when b is at least the epoch loss the stop enforces.** At kappa 200 (b = 0.5%, the same level as the 0.5% stop) every row is inside 1/M. At kappa 500 (b = 0.2%, the repo's test default) the rate is 2 to 3 times 1/M, because epochs lose more than b (T3'' in CANARY_PROOFS). **Set b equal to the stop level, not below it.**
- **Multiplicity**: expected false promotions per pool-window scale with candidates. At kappa 200 and M = 50, a candidate has a 0.7% chance, so 5 candidates in 6 pools give about 0.2 false promotions per half-year across the whole set. M = 100 makes it about 0.1.
- **Speed is the price**: the safe rows promote 17 to 25% of true winners inside 181 days (median day 150 to 163). Promotion is a half-year to year process at this setting, not a month.
- **Thin pools break the test**: with the thin USDC/cbBTC rising window included, the kappa 200 false rate at M = 20 rises from 2.0% to 4.8%, and at M = 100 from 0.36% to 2.4%. A series that is zero most days with a few large moves is not a sample. **Add a minimum of active epochs**: I tried a floor of 80; it does not lower the rate, it only delays promotion (wealth stays at the cap), so it is a sanity check, not a control. A better rule for thin pools is to not run a judge below a revenue floor (section 3).
- An earlier run of mine suggested the false-hit rate has an M-independent floor near 5 to 8%. That was the corrupted cbBTC series; it is gone with that run removed.

## 3. Self-financing checkpoints (fee-budget gate)

Rule (`ORCFEE`): after a new oracle round, a swap takes the checkpoint only if the pool accrued at least F dollars of fees since the previous checkpoint; a poker takes it after 6 hours regardless. Gas per checkpoint $5.92 (658k gas, 5 gwei, ETH $1,800).

| pool / window | no gate: cp/day, gas % of fees, rank, found | F = $59 | F = $118 | F = $296 |
|---|---|---|---|---|
| WBTC/USDT main | 21.2, 5.4%, 0.94, 3 of 8 | 14.3, 3.6%, 0.91, **8 of 8**, 0 false | 9.9, 2.5%, 0.97, 7 of 8, 2 false | 6.1, 1.5%, **0.72, 1 of 8** |
| WBTC/USDC main | 21.9, 4.7%, 0.80, 8 of 10 | 18.3, 3.9%, 0.97, 9 of 10, 0 false | 14.5, 3.1%, 0.96, 10 of 10, 2 false | 7.8, 1.7%, 0.93, 9 of 10, 1 false |
| WBTC/USDT crash | 31.3, 0.92, 4 of 8 | 24.9, 0.97, 7 of 8 | 19.2, 0.97, 7 of 8 | |
| WBTC/USDC crash | 31.0, 0.92, 4 of 7 | 26.1, 0.99, 6 of 7 | 20.3, 0.96, 7 of 7 | |
| ETH/LINK crash | 24.7, 0.95, 12 of 14 | 20.1, 0.99, 14 of 14 | 17.5, 0.99, 14 of 14 | |
| WBTC/USDC rising | 20.1, 0.77, 10 of 11 | 16.2, 0.80, 9 of 11 | 14.0, 0.81, 9 of 11 | |
| ETH/DAI main (no winners) | 28.6, 17.8% of fees, 0.99 | 3.4, 2.1%, 0.97 | 3.2, 2.0% | 3.2, 2.0% |

Findings:
- **A fee-budget gate does not hurt the judge.** Rank agreement stays 0.91 to 0.99 (one window, WBTC/USDC rising, is 0.80 against 0.77 without the gate), winners found hold or improve in 5 of the 6 cases that have winners (WBTC/USDC rising finds 9 of 11 against 10), and checkpoints per day fall 15 to 35%.
- **F around $59 (gas = 10% of the budget) is the setting that never produced a false alarm.** F = $118 gave 2 false alarms in two pools; F = $296 breaks WBTC/USDT (1 of 8 found).
- **ETH/DAI** ($952/day of fees) cannot afford per-swap checkpoints (18% of fees); with the gate it settles at the 6-hour poker rate (3.3 per day, 2% of fees). It has no winners, so it only needs the safety layer.
- Why accuracy does not drop (it rises in most cases) is not understood; the gate moves checkpoints to swaps that follow real fee accrual. Treat it as an observation, not a mechanism.
- **Open design point**: an inline checkpoint costs the swapper 658k extra gas, which aggregators will route around. The tip has to come out of the fee budget (that is what F bounds), or the checkpoint is taken by a separate `poke()` paid from sleeve fees. This is not built.

### 3b. poke() instead of an inline checkpoint (tested after the decisions)

`ORCDELAY` in `judge.py`: a keeper takes the checkpoint D seconds after each new oracle round, at the first swap record at or after that time. Five pool-windows (WBTC/USDC and WBTC/USDT in main and crash, ETH/LINK crash), 47 true winners, `pokedelay.py`.

| checkpoint | winners found | false alarms | mean rank agreement | checkpoints per day |
|---|---|---|---|---|
| first swap after the round (baseline) | 31 of 47 | 0 | 0.91 | 21 to 31 |
| poke 60 s after | 46 of 47 | 4 | 0.94 | about the same |
| **poke 300 s after** | **46 of 47** | **3** | **0.97** | 4 to 8% fewer |
| poke 900 s after | 36 of 47 | 2 | 0.97 | 14 to 15% fewer |

- **A keeper checkpoint 1 to 5 minutes after the round is as accurate as the inline one, and finds more.** At 15 minutes winners found drop to 36 of 47, so the keeper deadline should be about 5 minutes, with the 6-hour poker only as a backstop.
- The false alarms (3 to 4 in 100 candidates) are the judge calling a non-winner positive at t >= 2. They are a promotion-test input, not a promotion; the M = 50 wealth rule filters them.
- Why the inline baseline is worse is not understood; the first swap after a round is often a rushed arbitrage trade. Observation, not mechanism.
- So the decided design stands: swaps record the round (cheap), `poke()` checkpoints within about 5 minutes, tip from sleeve fees, gated by the fee budget.

## 4. Reference feeds per pair (Chainlink mainnet registry, fetched today)

Source: Chainlink's public registry `reference-data-directory.vercel.app/feeds-mainnet.json` (the data behind [docs.chain.link price feeds](https://docs.chain.link/data-feeds/price-feeds/addresses?network=ethereum)); thresholds and heartbeats change, re-check before building.

| input | deviation / heartbeat |
|---|---|
| ETH/USD, BTC/USD, ETH/BTC | 0.5% / 1h |
| LINK/USD | 0.5% / 1h (one proxy), 1% / 1h (two others) |
| UNI/USD | 1% / 1h |
| DAI/USD | 0.25% / 1h |
| USDC/USD, USDT/USD | 0.25% / 23-24h |
| WBTC/BTC | 0.5% / 24h |
| **cbBTC/USD** | **2% / 24h** (too coarse; use BTC/USD) |
| LINK/ETH | 1% / 6h; UNI/ETH 2% / 24h (avoid; compose from USD feeds) |

Every pool in scope has a route: ETH/USDC, ETH/USDT, ETH/DAI = ETH/USD (stable leg ~1); WBTC/USDC, WBTC/USDT, USDC/cbBTC = BTC/USD (no direct WBTC/USD; cbBTC and WBTC peg risk is outside the feed); ETH/WBTC = ETH/BTC; ETH/LINK and ETH/UNI = composite of two USD feeds (effective resolution about 1%).

How much feed resolution costs, summed over all pool-windows (109 true winners):

| feed | winners the judge finds | false alarms |
|---|---|---|
| 0.25% / 1h (not offered on mainnet) | 89 of 109 | 1 |
| **0.5% / 1h (best mainnet)** | **71 of 109** | 0 |
| 1% / 1h (composite pairs) | 51 of 109 | 0 |
| 0.5% / 6h | 50 of 109 | 0 |

So the on-chain judge sees about two thirds of the winners on the best feeds and about half on composite pairs. It misses winners; it does not invent them. One unverified way past the push-feed limit is a pull-based report (Chainlink Data Streams, [onchain verification docs](https://docs.chain.link/data-streams/reference/onchain-verification)); the docs give no mainnet gas figure and describe two billing models, so cost is unknown and needs an on-chain measurement.

## 6. Bounded dynamic fee: does the gain hold across regimes?

`flow.py`, ETH/USDC 0.05%, feed 0.5% / 1h, rule max(base, alpha * |feed deviation|) on swaps that correct the feed. Surcharged swaps that are not true arbitrage are counted as lost (fee and markout both zero).

| window | base net APR | alpha 0.3 | alpha 0.5 | alpha 0.7 | retail surcharged (alpha 0.5) | their fees + markout |
|---|---|---|---|---|---|---|
| falling (main) | -0.27% | +0.34% | +0.66% | +0.95% | 5.6% of volume | 0.13% + 0.13% |
| rising (bull) | -0.30% | -0.29% | -0.06% | +0.11% | 7.9% of volume | 0.13% + 0.14% |

- **The sign of the gain is stable; the size is regime-dependent** (+0.24 to +0.93 points at alpha 0.5; +0.41 to +1.22 at alpha 0.7).
- **The downside is already inside the numbers and bounded**: the worst case is losing every surcharged retail swap, about 0.27 points of APR. Losing arbitrage flow to another venue cannot hurt the LP (its net on that flow is negative). So the downside is about 0.27 points against gross arbitrage gains of +0.5 to +1.2.
- The model stays first-order and conservative in one direction; its open assumption is that arbitrage still pays the fee up to the surcharge. A live test cannot confirm the gain in 181 days (swap-level A/B t = 1.2 to 1.8), so **shadow mode is the evidence**: the hook logs, per swap, the surcharge it would have charged (counterfactual revenue) and the surcharged volume share. Go-live rule: counterfactual surcharge revenue exceeds the retail upper bound (surcharged volume x base fee) by a margin the depositor sets. Not built.
- Not run: the 0.05% pools in the crash window (a 96 MB swap record to fetch) and ETH/USDT 0.05% in the rising window; ETH/USDC 0.05% in the other two windows is above.

## 7. Stop level and stress gap

Stop sweep (`stopsweep.py`): WBTC/USDC, WBTC/USDT in three windows plus ETH/USDC in two (8 pool-windows x 20 strategies).

| stop | hedged winners | dual-gate winners | median worst epoch | stops per year (median) | strategies with worst epoch below -1% |
|---|---|---|---|---|---|
| 0.25% | 48 | 24 | -0.45% | 48 | 23 of 160 |
| **0.5%** | 66 | **30** | -0.67% | 16 | 30 of 160 |
| 1% | 70 | 27 | -1.07% | 6 | 99 of 160 |
| 2% | 65 | 23 | -1.74% | 2 | 104 of 160 |
| off | 58 | 22 | -1.74% (p10 -4.6%) | 0 | 98 of 160 |

- **0.5% is the knee**: more winners than any tighter stop, worst epoch about a third of the unprotected level, and it matches b = 0.5% in section 2. Keep it for the volatile 0.3% class.
- Stress gap (observed largest moves in the three windows): ETH 6-hour max 18.8%, ETH 24-hour max 24.8% (p99.9 13.7 to 18.9%); BTC 6-hour max 14.5%, 24-hour max 19.1% (p99.9 8.4 to 13.0%). **G = 20% covers every 6-hour move and nearly all 24-hour moves**; the two largest ETH 24-hour moves (24.8% and 20.2% in log terms) slightly exceed it. Keep 20% for ETH and BTC pools; LINK and other higher-volatility pairs would need 30% (not measured).
- The stress table (loss at G = 20%, fraction of sleeve NAV): half-width 0.2% to 5% = 8.3 to 9.5%; 10% = 7.0%; 20% = 4.3%; 40% = 2.5%; 80% = 1.1%. This is the exposure a promoted incumbent carries; the stress cap bounds candidates, not the incumbent.
- Not tuned: the stress budget (4e14 in tests is a placeholder). Candidate weights at budget/loss are small (about 0.4% for a tight range); the benefit of a candidate is statistical, the capital benefit arrives at promotion.

## What changed in earlier claims

- "1/M false promotion" now has a stated condition: b at least the stop level (kappa 200); at the repo's b = 0.2% it fails by 2 to 3 times.
- "ETH/USDC 0.3% has winners" becomes: only when ETH falls.
- "0.5%/1h feed finds 12 of 22" (three pools, one window) becomes 71 of 109 over seven pool types and three windows.
- "Self-funding judge" is now measured: a $59 fee budget per checkpoint, about 2 to 4% of fees.

## Decisions for you

1. **b = 0.5% (kappa 200), M between 50 and 100?** M = 50 promotes 25% of winners in 181 days with 10% any-false in a 20-candidate pool; M = 100 promotes 17% with 5%. Candidates per pool will be far fewer than 20.
2. **Fee-budget gate at about $59 of fees per checkpoint plus a 6-hour poker?** And who pays the inline checkpoint gas: tip from fees, or a separate `poke()`.
3. **How to treat ETH pools in rallies**: accept an empty candidate list (the incumbent holds), or add WBTC pools first.
4. **Data Streams**: worth a cost measurement, or stay on push feeds (about two thirds of winners visible)?

## Not done

- Nothing in `canary/` changed; hook size margin is still 16 B and the fee policy, fee-budget gate and b = 0.5% default are unbuilt.
- Stress budget and per-class stop levels beyond the volatile 0.3% class are untuned.
- ETH/UNI, ETH/WBTC and the stable pools were not rerun in the new windows.

## Round 3: fixes and new findings (2026-11-18, later)

Scripts added: `pipeline.py`, `persist.py` (plus the fee table below). Summaries: `sum_usdccbbtc3000_gap2.json` replaces the corrupted gap run.

### Fixed

- **cbBTC crash window**: the four spike rows (blocks 24394173 to 24394181, price 6.5e6 then back to the identical price) are dropped; the corrected run has worst day -2.9%, 0 winners, twin -0.4%. The windows table is now complete for that cell.
- **Revenue floor is measurable.** Fees per day by pool-window (USD, from the swap records): every pool-window above the line has at least 113 swaps/day, at least 171 active days and at least $2,300/day (ETH/USDC $13.9k to 15.9k, WBTC/USDC $2.8k to 5.6k, WBTC/USDT $2.3k to 18.2k, ETH/LINK $5.5k to 13.7k, USDC/cbBTC gap and main $3.2k and $4.4k, ETH/USDT $2.7k to 13.9k). The one outlier is **USDC/cbBTC rising: 4 swaps/day, $4/day, 102 active days**, and it alone drives the false hits that no M removes. A floor of about 100 swaps/day or $1,000/day of fees (the fee-budget gate then affords 17 checkpoints a day at $59 each) separates them cleanly.
- **False-promotion frontier with the floor** (13 pool-windows above it x 20 candidates, 105 true winners): kappa 200 holds 1/M at every M (per candidate 2.3% at M = 20, **0.89% at M = 50** against a 2% bound, 0.45% at M = 100). kappa 500 violates at every M (3.4% at M = 50); kappa 100 is safe (0.2% at M = 50) but promotes 2 of 105 within 181 days. The earlier "5 to 8% floor" really was the corrupted run plus the thin window.

### New finding: hedged winners persist, but most are raw losers

`persist.py` carries each strategy configuration into the next contiguous window (rising to crash, crash to falling; 58 winners carried).

- **Hedged edge persists.** 78% of hedged winners are winners again in the next window (45 of 58); median hedged excess +4.2% APR (positive for 90%). The cross-window correlation of hedged APR over all 20 strategies is 0.83 to 0.96 in four of the six pool pairs (WBTC/USDT rising to crash is 0.06).
- **Raw excess is structural, not luck, and it is negative for active strategies.** Median raw excess next window: recentre -10.4% APR (positive in 11%), range-order -12.9%, trend -16.2%, volatility-scaled -42.5%; raw A-to-B correlation +0.4 to +0.65. Only **static ranges** are near zero or better: +2.3% for the +-50% range (positive in 50%), -4.6% at +-30%, -14.7% at +-10%.
- **A raw gate based on the previous window does not fix it.** Among hedged winners with raw >= -2% APR in A, the next-window raw median is -6.5% (27% positive); with raw >= +5% in A it is -8.6%. Raw excess changes level with the market regime even where its family sign persists.
- **End-to-end pipeline** (`pipeline.py`, kappa 200, M = 50, 7 gate-passing epochs): with the per-epoch dual gate, 10 promotions of 260 candidates (9 true winners, 1 false), median day 160. The "after promotion" numbers in that script are 5 to 30 days annualised and not usable; the cross-window test above is the real out-of-sample evidence.

What this means: the judge and the promotion test do their job (real hedged edge, found late, few false promotions). The open problem is the value to an **unhedged depositor**. Hedged winners earn their edge only if the delta difference to the twin is hedged, and no strategy except a wide static range keeps raw excess at or above zero in both windows. The per-epoch dual gate as built is too noisy to stand in for that.

Options (none built; need your decision):
1. **Promote only what keeps raw excess**: make the depositor class's win test a raw one and accept very few promotions (wide static ranges), with the hedged class explicitly labelled as needing an external hedge.
2. **In-pool delta matching (reasoned, not measured, and only half feasible)**: the sleeve would trade its inventory toward the twin's composition at each checkpoint. A spot-only sleeve can add exposure to an asset by buying it but cannot go short, so it can fix a sleeve that is under-weight the volatile asset and cannot fix one that is over-weight it without unwinding the LP position. The in-kind exit already exists for the second case, at the cost of closing the strategy. This is not a hedge, so it does not turn hedged winners into raw winners.
3. **Lead with what is robust**: safety layer, the bounded dynamic fee on 0.05% pools, and static-range promotion on WBTC pools; keep active-strategy promotion as an opt-in hedged class.

### Stress budget (reasoned from the numbers above)

A candidate's score is the sleeve's excess per unit of its own NAV, so the stress cap changes its weight, not how fast its wealth grows or when it is promoted. The budget therefore sets only two things: the worst-case gap loss a candidate may inflict on the pool, and the income it earns while on trial (weight x hedged edge of about +4% APR, which is roughly 0.016% of pool NAV a year at the 0.4% weight a tight range gets). The candidate stage is evidence-gathering, not income. Suggested rule: size the budget as the total NAV the pool is willing to spend on discovery in one gap event, for example 0.05% per candidate with at most 5 candidates (0.25% of NAV, a bit under two weeks of fee yield on a 0.3% pool earning 1.4% a year). The incumbent is not covered by this cap, which is the real exposure after a promotion (1.1% to 9.5% of sleeve NAV at G = 20%, by range width).

### Correction to section 1: the three remaining pools in all windows

| pool | rising: hedged / dual / oracle | crash | falling |
|---|---|---|---|
| ETH/WBTC 0.3% | 6 / 0 / 1 | **14 / 12 / 13** | 0 |
| ETH/DAI 0.3% | 5 / 4 / 0 | 0 | 0 |
| ETH/UNI 0.3% | 0 | 0 | 0 |

- **"No winners measured" for ETH/WBTC and ETH/DAI was a one-window result.** ETH/WBTC has the best dual-gate crash result of any pool (12 of 14 hedged winners also pass the raw gate); ETH/DAI has winners only when ETH rises. Both are regime-dependent, like ETH/USDC.
- **Only ETH/UNI and ETH/USDT have no winners in any of three windows.** Those two are the robust no-winner pools.
- Totals over 9 pools x 3 windows x 20 candidates: hedged winners 38 rising, 49 crash, 47 falling; dual-gate 18, 28, 20; oracle judge 23, 36, 26. Every window has winners somewhere, and no single pool has them in every window except the two WBTC pools.
- Pool classes for the scope decision (replay doc section 13) become: **robust** (WBTC/USDC, WBTC/USDT); **regime-dependent** (ETH/USDC and ETH/LINK in falling markets, ETH/WBTC in a crash, ETH/DAI in a rally, USDC/cbBTC when it is liquid enough to pass the revenue floor); **no winners** (ETH/UNI, ETH/USDT 0.3%); **fee policy only** (0.01% and 0.05% volatile pools, unchanged).

## Round 4: the full rule, raw baselines and validity repairs (2026-11-19)

Trigger: `research/reports/Canary concept validation and improvements.md` said the replay never tested the rule Canary advertises, that the 1/M bound and the loss floor need conditions we had not checked, and that the static-range lane contradicts the identical-twin rule. All three were checked against the code and the data. Scripts: `judge.py` (frozen own-entry control, full-rule score, raw baselines, P&L decomposition, `DIAG`), `fullrule.py`, `decomp.py`, `floorcheck.py`, `fwer.py` (`WK`, `CLIPB`). Summaries: `sum_*_v2.json` (27 pool-windows; each reproduces its earlier `truth` and oracle numbers exactly). Outputs: `o_fullrule.txt`, `o_decomp.txt`, `o_fwer_clip.txt`, `o_floorcheck.txt`, `o_inline_diag.txt`.

### 4.1 The replay now tests the advertised rule

Scores, all on the oracle judge (0.5% / 1h feed) and summed per day: **H** hedged excess over the full-range twin (the old score); **F** the full rule `h_cand - max(h_incumbent, h_full, h_frozen_own_entry)` (the incumbent is the full-range twin in this replay, so the frozen own range is the extra control); **O** management only, `h_cand - h_own`; **RF** raw net excess over the full-range twin; **RS** raw net excess over a declared static +-50% range. A winner has APR > 0 and ordinary daily t >= 2. Revenue floor (100 swaps/day and $1,000/day) leaves 22 of the 27 pool-windows (440 candidate runs); ETH/DAI in all windows, ETH/WBTC falling and USDC/cbBTC rising are below it.

| score | winners of 440 | what it measures |
|---|---|---|
| H (old) | **81** | hedged excess over full-range |
| F (full rule) | **1** | hedged excess over the best control |
| O (management only) | 19 | candidate minus its own frozen entry |
| RF (raw vs full-range) | 1 | what an unhedged depositor gets over the passive twin |
| RS (raw vs static +-50%) | 0 | same, against an ordinary-LP baseline |
| F and the dual gate | 0 | |

The one F winner is ETH/WBTC rising, range-order 0.2 (F +2.05% APR, t 2.2, nine stops) and it is **-21.9% APR raw** against the full-range twin.

- **Hedged winners are the opening range, not management.** Of the 81 H winners the median hedged excess is +3.93% APR, which splits into **+3.97 configuration and 0.00 management**; management is positive in 41%. A frozen concentrated range, delta-hedged, earns more fees than it pays in adverse selection on these pools; moving it adds nothing.
- **Where raw excess goes** (median APR points against the full-range twin, 22 pool-windows): recentre fees +19.7, adverse selection -17.5, conversion cost -7.3, directional exposure -20.6, total -29.2. Range-order +20.8 / -16.7 / -6.4 / -20.4 = -24.8. Trend +24.8 / -20.2 / -12.0 / -20.1 = -32.6. Static +5.0 / -2.7 / -1.1 / -9.9 = -11.0. Active management collects 20 to 28 points more fees and pays nearly all of it straight back to adverse selection, then loses the conversion cost and the exposure difference. Protect-type strategies are within 0.5 points of the twin.
- **Persistence is the configuration persisting.** Truth-based winners carried to the next window: 64, **51 still win (80%)**, next-window hedged +4.26, next-window management effect **-0.77**, next-window raw vs full-range -7.46. With the dual gate: 26 carried, 9 still win (35%). Management-only winners (O): 14 carried, 1 still wins (7%): noise. (The oracle-series winner definition is stricter and gives 19 of 42, 45%; the 78% in Round 3 used the truth series, and the same definition now gives 80%.)
- **Power.** One 181-day window detects (t = 2) a management edge of about 5 to 9 APR points for the active families (static 2.4, recentre 6.3, range-order 5.2, trend 6.9, volatility-scaled 9.2) on F. Raw tests are much weaker, about 18 to 21 points. So the result is "no management edge of 5% or more APR in any of the seven families over three regimes", not "none exists". The 19 O winners against about 10 expected by chance and 7% persistence are consistent with no edge.
- **What this does to the old tables.** The 38 / 49 / 47 hedged-winner counts and the 28-dual-gate counts in section 1 and Round 3 are configuration winners. They stay valid as "the concentrated-range configuration beat full-range on a delta-adjusted basis", not as "a curator's management beat passive".

### 4.2 The 1/M bound needs the score clipped below at -b

The proof needs every epoch score >= -b (with kappa = 1/b). Real data have gap epochs far below that: ETH/LINK rising day 163 hedged excess **-18.3%**, ETH/USDT falling day 162 -4.1%, WBTC/USDC crash day 35 -1.25%. With the null built as before (mean removed, same days resampled), the expected number of false promotions over the 22 pool-windows is **above the Bonferroni bound for every M from 50 up** (10.9 against 8.8 at M = 50; 4.7 against 0.44 at M = 1000), and for the full-rule score it is 41.9 against 8.8. Mean removal turns a rare -18% day into a steady positive drift for everything else, which is exactly the floored-factor counterexample in the review. No positive evidence factor exists for an unbounded-below score (a two-point distribution breaks it whenever a loss exceeds 1/kappa), so the lower bound must be enforced by the protocol.

**Repair:** compute evidence on `x_clip = max(x, -b)`. Expected false promotions then (22 pool-windows, kappa 200): M = 20 7.8, M = 50 **2.6**, M = 100 1.1, M = 200 0.48, M = 500 0.15, M = 1000 0.07, against bounds 22 / 8.8 / 4.4 / 2.2 / 0.88 / 0.44; the full-rule score gives the same (8.2 / 2.7 / 1.2 / 0.46 / 0.16 / 0.07). **Power is unchanged** (the same 31 of 125 true winners reach M = 50, median day 146). The clip's cost is not statistical: the overshoot `max(0, -x - b)` is a real capital loss that carries no evidence, so it is bounded by the stress cap and the post-promotion limits, not by the evidence rule. A strategy that sells gap risk has a clipped mean above its true mean and can be promoted; the guarantee covers false promotion of strategies whose clipped score has non-positive mean, nothing more.

### 4.3 The loss floor needs the capital-coupled update

Counterexample from the review, reproduced: w0 = 1%, kappa = 200, scores +0.5% then -0.5%; investing 0.1% then 2% gives scored P&L **-0.95 bp**, below the -0.50 bp floor, because evidence is credited for the whole epoch although only a fraction of the allowance was exposed. Fix: let the executed fraction `c_t` in [0, 1] (the stress cap or allocation limit, fixed before the epoch) set both the exposure and the credit:

`q_t = c_t * w0 * W_(t-1)`, `W_t = min(M, W_(t-1) * (1 + kappa * c_t * max(x_t, -b)))`.

`floorcheck.py` checks it: 20,000 random heavy-tailed paths with random caps give **0 violations** of `scored P&L >= -w0/kappa - sum q_t * max(0, -x_t - b)`; with no epoch loss above b the floor is exactly `-w0/kappa`; the review's example gives -0.500 bp coupled; under a clipped mean <= 0 null with arbitrary caps, 40,000 paths cross M = 50 with probability **0.0054** (bound 0.02). Cost: evidence accumulates more slowly while the cap binds (credit scales with c). The prototype hook's `_close` still calls `betStep(s.W, e, ...)` with the unclipped, uncoupled epoch; its `_excess` already implements the full rule. The change needs the executed fraction stored per sub-epoch and, with the 16-byte size margin, the module carve-out first. Not done; main build.

### 4.4 Static ranges: decision

Under the identical-own-twin rule an unchanged static candidate scores zero against its own control, so it can never win the skill test (confirmed: 0 static winners on F). Decision: **dynamic skill is the only compensated service; static range choice is not paid.** The data support this separation: configuration is worth about +4% APR hedged, management 0.00. A deployer or depositors choose the incumbent's configuration (a mandate parameter, declared at pool creation, no performance fee). "Static-range promotion on WBTC pools" in Round 3 is withdrawn. A paid configuration lane would need its own score and its own honesty about what it measures.

### 4.5 Why the inline checkpoint scored worse than poke() (tested)

Hypothesis: the first swap after a new round is the arbitrage trade, so the pool sits far from the reference at that moment. Result (`o_inline_diag.txt`, four pool-windows): the pool is 0.3 to 2.7 bp further from the reference (median) at the inline checkpoint than at a poke 60 s later (ETH/USDC crash 15.0 against 12.3 bp, 40% against 34% above 20 bp; the WBTC pools and ETH/LINK 0.3 to 1.1 bp), and swap size at inline checkpoints is similar to all swaps. That is far too small to explain 46 of 47 winners found against 31 of 47. **The mechanism is not identified**; keep poke() because it works empirically and say so.

### 4.6 What can be claimed now, and what has to change

- Can claim: the test rejects. Of 440 candidate runs, 32 reach M = 50 on the old hedged score H (configuration winners), 8 on management-only O, 1 on the full rule F and 0 on raw RF (clipped, kappa 200, evidence alone). The one F crossing (ETH/WBTC rising range-order, raw -21.9%) is stopped by the dual gate, so **0 promotions** under the full rule with the gate. Against the bound (at most 8.8 expected false crossings at M = 50; 2.6 with the clip) that is within what chance allows. Reliable rejection is demonstrated, with a validity condition that is now stated and checked.
- Cannot claim: that active management beats passive for any depositor. No management edge of 5 APR points or more was found in seven strategy families across rising, crash and falling windows, and no raw net winner exists against either baseline.
- Open decision for you: the pitch. The evidence supports **bounded trials, honest rejection, safety layer (stop, in-kind exit, loss floor), bounded dynamic fee**, not "curators earn capital by beating passive". Whether a curator with an edge outside these seven families exists is unmeasured; the machinery would find one of 5+ points within a window. Recommended wording is in the review's section 5, minus the alpha language.
- Not fixed by research (needs people or money, not data): willingness to pay for rejection, who funds trials and checkpoints, a curator with a real edge, capacity at incumbent scale, and the post-promotion risk envelope (reduce-only emergency limits, bond coverage definition). The post-promotion envelope is a design item I have not written.
