# Canary research replay: winners, judges, trust speed (2026-11-18)

Data: real v4 swaps, exact-liquidity segments, 181 days (2026-05-20 to 2026-11-16). ETH/USDC 0.05% (310k segments) marked to Binance ETHUSDT 1s (15.6M seconds, no gaps, slow USDT/USDC basis removed). Two USDC/USDT pools marked to 1.0. Real block timestamps from RPC (every 400 blocks). $1M per strategy; conversions pay pool fee + 1bp (ETH) / 0.1bp (stables) + $5 gas, executed at the worse of pool and reference price.
Scripts: `research/lab/real/judge.py`, `pooled.py`, `speed2.py`. Raw outputs: `research/lab/real/out_*.txt`.

Judges: truth = continuous hedge marked to the reference; pool = marked to block-end pool prices (oracle-free, meter-style); rule B = Canary's daily endpoint score (one hedge per day, oracle only at day ends); two-speed = pool per day plus the running mean of (rule B - pool).

## 1. Is there a curator who can win?
ETH: no. The full-range twin itself made -0.70% APR hedged (fees roughly equal LVR). Excess over the twin, truth APR:
static +-10% -7.2, +-30% -9.6; re-centre +-2% -286, +-5% -205, +-10% -126, +-20% -94; volatility-scaled k=2 -202, k=4 -115; range-order re-ranging +-5% -146, +-10% -69; protective withdraw (leave when 1h vol > 1.5x or 2x the 7d vol) +0.33 / +0.40 (t-stat 0.0-0.1, no evidence).
Stables: static tight bands win, +2.24% (pool 7) and +1.45% (pool 8) over full range at +-0.05%, t-stats 4-12. This is range choice, not active skill. Narrow re-centring gives impossible numbers (-14,210% to +730% APR) because the replayed path ignores our own $1M of liquidity, which would have stopped the thin-pool off-peg trips: not credible either way.

## 2. Which judge ranks strategies right? (Spearman rank agreement with truth)
| | ETH | stable 7 | stable 8 |
|---|---|---|---|
| pool-native | 0.67 | 0.76 | 0.79 |
| rule B | 0.99 | 1.00 | 1.00 |
| two-speed | 0.99 | 0.76 | 0.79 |
Pool-native over-promotes: stale gaps up to +190 points APR on ETH; range-order +-10% shows +22% pool-native vs -69% truth; static +-30% +14% vs -10%. The two-speed correction lags when the gap comes in bursts. Rule B (oracle once a day) is the right score; the pool-native meter belongs in fee accounting and early warning, not in the score.

## 3. How fast does trust accrue? (mixture-of-bet-sizes wealth on rule B, cap 20)
Losers lose capital fast: ETH re-centre +-2% halves its wealth by day 5 and is below 0.1 by day 30; stable re-centrers by day 2 / day 5.
Winners earn it slowly: the best stable bands pass W = 2 at day 13-29 and end at W = 4.3-9.7 after 181 days; none reaches 20 (extrapolated about 8 months at the best rate).
Clocks: tick time is worse on stables (W 1.2-6.8 vs 7.6-9.7 daily), volume time about equal to daily, the clock mixture lands between: no speed-up. Pooling the two stable pools: daily correlation 0.83-0.97 (same market), pooled wealth sits between the two single pools: no speed-up. Shadow warm start cannot change calendar speed (it only moves when capital is at risk).
Caution: the bet-size mixture can lift a loser for a while (ETH re-centre +-20% reached W = 2.3 on a lucky high-bet component while its truth was -94% APR); W = 2 is not promotion, but displays should not treat it as evidence.

## Implications
1. On ETH/USDC there is nobody to promote in this window; Canary's demonstrated value is cutting capital to losers within days.
2. The only real winner (stables) is a passive band choice. Under the two-lane design that is configuration, not a curator, so even there Canary would not promote anyone.
3. Use rule B as the score. Do not score from pool-native marks.
4. Trust is slow by construction (months), and none of the tested fixes changed that. The pitch should own it: fast to cut, slow to trust.

## 4. Correction: how slow is slow (slow.py, slow2.py)
The "about 8 months" in section 3 was mostly an artifact: each bet size in the mixture was capped at 20 separately, so the average only reaches 20 when every bet size has. Capping the combined weight instead, the stable winners reach 20x in 28-59 days.
Theory for daily epochs: days to 20x at the best bet size = 2 ln 20 / IR_day^2 = 2187 / IR_year^2 (IR 1: 6 years; 2: 1.5 years; 3: 8 months; 5: 3 months; 10: 3 weeks), plus about 73% for a 9-size mixture.
Validity bug found: the clipped rule s = clip(e/b, -1, 1) is not a valid test when daily excess is negatively skewed (many small fee days, rare big loss days, which is the LP profile). Big bets then wager on the sign of each day. ETH re-centre +-20% (IR -1.8/yr, -94% APR) reached 20x at day 167 under the clipped rule. Without the clip (a bet size dies if one day's loss exceeds 1/kappa), no ETH loser reaches 20x (re-centre +-20% ends at 0.065), and the stable winners reach 20x in 21-145 days (IR 6-17/yr).
Worst single-day hedged excess on ETH: -34% to -39% for re-centring, -8% for static +-10%. These are far beyond b = 0.2%, so Canary's T2/T3 bounds hold only if Leash enforces the per-epoch loss bound before the fact, or the bet is unclipped and sized at kappa <= 1/(worst allowed epoch loss).

## 5. Research round 2 (items 1-4), 2026-11-18
Engine additions in judge.py: GUARDBP (act only when |pool/ref - 1| < guard, Canary's MAX_DEV), STOPB (Leash stop: exit to the twin's composition when the running hedged loss vs the twin since the epoch start passes B; the stop closes the sleeve's epoch, like CanaryHook's checkpoint on every action), KMAX (valid betting: no clip, bet sizes <= KMAX, cap on the combined weight), RBH (rule B with hourly endpoints), SNAP (adversarial mark push), TWAPS (time-averaged mark), raw unhedged excess, Binance-aware strategies (cexprotect, trend). New pool: ETH/USDC 0.3% rebuilt on exact liquidity (69,432 segments, 99% of swaps within 1%).

### Item 1: repairing the guarantee
- The -34% to -39% days were a pool excursion: on day 36 the 0.05% pool's price fell to $942 while Binance was ~$1,600 (51% off, thin liquidity), and pool-price-driven strategies re-centred there. Canary's MAX_DEV guard prevents it. With the guard (200bp) alone: re-centre +-5% -205 -> -91 APR, +-10% -126 -> -43, +-20% -94 -> -16; worst day -39% -> -7.4%.
- The stop must obey the guard too (without it, stops fired during the excursion and lost 21% in a day), and must close the epoch (otherwise rule B's fixed delta keeps the excess drifting after the stop).
- Guard + 1% stop + valid betting (kappa <= 50): no loser is promoted on any pool (ETH losers end 0.11-0.58x; stables 0.15-0.25x). Worst epoch still -1.3% to -7.6% on ETH (gaps between swaps, and guard-blocked periods), so the guarantee needs a stated gap allowance: P(false promotion) <= 1/M + P(some epoch loss beyond 1/kappa).
- Stables (0.05% stop, kappa <= 1000): static +-0.1% / +-0.2% reach 20x in 107-157 days. The stop hurts the tightest band (+-0.05%: 13 stops, +2.24% -> -3.16% APR): stop levels need per-strategy tuning. Capped bets also slow demotion (re-centre +-2% ends 0.11x instead of 0.02x).

### Item 2: snapshot manipulation
- Pushing the daily point mark 1% in the curator's favour (greedy each day, marks chained) inflates rule B a lot: ETH 0.3% re-centre +-10% -7.6 -> +21.5 APR, trust 0.65x -> 4.4x; range-order +-5% -46 -> +21 APR.
- Cost to hold the pool price 1% off for one block at median depth ($7.3M): about $220 (fees + one block of arbitrage). A 1h pool TWAP mark costs about 300 x $182 = $55k per push and keeps accuracy (rank agreement 0.36 vs 0.33 for a point mark).
- Use Chainlink, or a median of Chainlink and a pool TWAP of 30+ minutes. Never mark at pool spot.

### Item 3: looking for a winner
- ETH 0.05%: still none. Binance-vol protect +0.34-0.38% APR (1.04x, statistically zero); trend-skewed bands -45 to -98.
- ETH 0.3%, continuous-hedge truth: real winners. Range-order re-ranging +-10% +17.0 APR (t 10.7), +-5% +13.4 (t 3.5), re-centre +-20% +8.2 (t 5.0), +-10% +7.6 (t 2.5), static +-20% / +-30% +6.1 / +6.9 (t 8.1 / 6.6). Range-order +-10% beats its own static +-10% band (+1.0) by 16 points: active skill.
- Rule B cannot see them: rank agreement 0.33 daily, 0.45 hourly; range-order +-10% scores -21.8 (daily) / -10.7 (hourly). The judges measure different things: continuous hedge (fees vs arbitrage losses, direction removed at every swap) vs once-per-epoch hedge (also charges intraday trend against short gamma).
- Unhedged, which is what depositors hold: range-order +-10% -45.4 APR, re-centre +-20% -15.3, static +-20% / +-30% +15.5 / +16.5. The hedged winners accumulated ETH while ETH fell.
- Open design question: reward skill net of direction (hedged), or the outcome depositors get (unhedged)? Only the static wide bands win under both in this window.

### Item 4: wash trading
- A curator wash-trading through its own range pays F and gets back its share s of F. The direct performance fee pays when s > 1/(1 + fee rate): above 83% at a 20% fee. Trust gains lower that threshold further.
- Measured share of active liquidity for a sleeve centred on the price (volume-weighted): ETH 0.05%, $1M +-2% median 60% / p90 92%; +-5% 37% / 81%; $10M +-2% 94% / 99%. ETH 0.3%, $1M +-2% 28% / 55%; $10M +-5% 61% / 83%. So big narrow sleeves in thin pools sit above the threshold much of the time.
- Defences: (a) score against the range twin (same range, same fee growth per unit liquidity), which cancels wash inflation exactly; (b) cap a sleeve's share of active liquidity (e.g. 50%: each 1% of score inflation then costs about 1% of the sleeve's value, so it never pays).

## 6. Fourteen pools (2026-11-18)
Same window, same engine and settings for every pool: guard (200bp volatile, 50bp stable), daily stop (1% / 0.05%), valid betting (kappa <= 50 / 1000), hourly rule B, raw unhedged. Pools rebuilt on exact liquidity (all within 0.4% of actual swap input), marked to Binance 1s (ETHUSDT, BTCUSDT, ETHBTC, UNIUSDT/ETHUSDT, LINKUSDT/ETHUSDT). Files: `research/lab/real/pools/` (sum_*.json per pool, o_*.txt raw output, aggregate.py). 1-minute references overstate truth by 1.5-16 points APR (interpolation hides intra-minute moves), so all truth numbers use 1s.
Pools: ETH/USDC 0.05% and 0.3%; ETH/USDT 0.05% and 0.3%; WBTC/USDC 0.05% and 0.3%; USDC/cbBTC 0.3%; ETH/WBTC 0.01%, 0.05%, 0.3%; ETH/UNI 0.3%; ETH/LINK 0.3%; two USDC/USDT pools.

Totals: 256 strategy runs; 46 hedged winners (truth > 0, t >= 2), 7 depositor winners (raw > 0, t >= 2), 6 under both (all static stable bands); the valid rule promoted 5, all on stables.

Findings:
1. Fee tier decides it. No 0.01% or 0.05% volatile pool has a single hedged winner (ETH/USDC, ETH/USDT, WBTC/USDC, ETH/WBTC x2). Four 0.3% pools do (ETH/USDC, USDC/cbBTC, WBTC/USDC, ETH/LINK); ETH/USDT 0.3%, ETH/WBTC 0.3% and ETH/UNI 0.3% have none. The full-range twin itself earns +1.0 to +2.6% hedged in 0.3% pools and about 0 in 0.05% pools.
2. One active family wins repeatedly: range-order re-ranging (re-range by placing the new range on one side of the price, no swap). In the four 0.3% winner pools it makes +5 to +13% APR (t up to 13) and beats the static band of the same width: USDC/cbBTC +-10% +12.8 vs static +6.5; WBTC/USDC +10.1 vs +5.5; ETH/LINK +-5% +8.6 vs static +-10% +4.4; ETH/USDC +-20% +9.1 vs static +-20% +5.2. Volatility-scaled width, protect (pool or Binance vol) and trend skew never win hedged.
3. Canary's judges miss them. Daily rule B scores every volatile-pool winner negative (-0.1 to -39); hourly rule B pulls them to roughly 0 (-16 to +3.6). The valid betting rule promoted none of them (W max 1.0-1.2).
4. Depositors would not have wanted them in this window: unhedged, the active winners lose to the twin (-2 to -34 APR); only wide static bands are positive unhedged and none significantly (t <= 1.6) outside the stables.
5. The one "false promotion" is the stable +-0.05% band: it reached 20x on real performance, then the 0.05% stop whipsawed it to -3.2% APR and it was demoted to 0.51x. It is a stop-tuning problem, not a scoring failure.

Implication: active skill exists, in a specific place (0.3% pools, range-order re-ranging), but it is skill net of direction, which an hourly endpoint judge only half sees and which depositors did not experience in a falling market. The next judge test is a feasible on-chain approximation of the continuous hedge (per-swap marks at a Chainlink-like reference that updates on 0.5% deviation or a 1h heartbeat).

## 7. Repairing the five soft spots (2026-11-18)
Scripts: `research/lab/real/pools/` (judge.py with ORCS/STOPB, judge_eval.py, theory.py, stability.py, lanes.py; sum_*_s5.json = the 12 volatile pools with a 0.5% stop; sum_*_bull.json = the rising-market window). Code: `canary/src/CanaryHook.sol`, `CanaryMath.sol`, `ChainlinkRefOracle.sol`, tests `test/CanaryHook.t.sol`, `test/CanaryRepair.t.sol`.

### 7.1 A judge Canary can run on chain (the daily judge could not see the winners)
Design: marks come from a Chainlink-style feed that updates on its own clock (a new round when the reference moves DEV from the last round, or after a heartbeat). The first swap after each new round is a scoring checkpoint; the hedge delta resets there and the sleeve and its twins are valued at the round's price. No keeper, and the curator cannot pick the moment. The simulated feed updates independently of swaps (an early version let it update at swap times with a fresher price and was too generous).
Rank agreement with the continuous-hedge truth across strategies, per pool (12 volatile pools, 0.5% stop runs):
| judge | median | range | checkpoints/day |
|---|---|---|---|
| daily rule B | 0.75 | -0.11 to 0.99 | 1 |
| hourly rule B | 0.93 | 0.24 to 0.99 | 24 |
| oracle 1% / 1h | n/a | 0.59 to 0.99 | 22 |
| oracle 0.5% / 6h | n/a | 0.38 to 1.00 | 19 |
| oracle 0.5% / 1h | 0.97 | 0.78 to 1.00 | 31 |
| oracle 0.25% / 1h | 0.99 | 0.93 to 1.00 | 59 |
The pools where the daily judge failed (ETH/USDC 0.3% 0.29, USDC/cbBTC 0.15, WBTC/USDC 0.3% 0.07, ETH/LINK -0.11) reach 0.87, 0.88, 0.92, 0.84 at 0.5% / 1h.
Recovery of the 39 hedged winners (truth > 0, t >= 2): oracle 0.5%/1h recovers 23 (4 false alarms: positive on the judge, negative on truth); 0.25%/1h recovers 33 (3); 1%/1h 18 (1); 0.5%/6h 15 (3). Use the feed's own deviation and heartbeat; 0.5% / 1h is the standard Chainlink setting for ETH/USD and BTC/USD.
Trust speed with the repaired rule and oracle-judge scores, bet size kappa = lambda / b: with kappa <= 200 (b = 0.5%) the mixture promotes 8 strategies in 134-175 days (7 genuine winners; the one loser, ETH/LINK re-centre +-2%, reached the cap on day 59 and was wiped out by a tail event afterwards); a single bet size of 200 doubles the best winners' wealth in 18-60 days and reaches the cap in 18-100 days. With kappa <= 100: one promotion (a winner), no losers. With kappa <= 50 none in 180 days. Speed is set by the epoch-loss bound b, not by the clock.
Cost: about 0.66M gas for a swap that takes the checkpoint with two sleeves (cold storage, per transaction); swaps with no new round pay +53.9k over a plain swap (117.8k). That is cents on an L2, a few dollars per checkpoint on mainnet at 10 gwei: ship on an L2, or throttle checkpoints (minimum gap) / pay a poker.

### 7.2 Guarantees, restated and checked
Rule (valid): W' = min(M, W * max(0, 1 + kappa x)), x = epoch excess over benchmarks, kappa = lambda / b, weight w = w0 W.
- T2' (loss floor, path-wise, always): lifetime scored P&L >= -(w0 / kappa) (1 + sum W_{t-1} kappa (-x_t - b)^+). Proof: with the floor correction delta_t = max(0, -W_{t-1}(1 + kappa x_t)) and the cap only lowering W, kappa sum W_{t-1} x_t >= W_T - W_0 - sum delta_t, and delta_t <= W_{t-1}(kappa(-x_t) - 1)^+. Held on 256/256 rule-B series (kappa 50) and 240/240 oracle-judge series (kappa 100), tight (equality) in most.
- T3' (no false promotion): if every epoch loss <= b and the curator has no edge, W is a nonnegative supermartingale: P(W ever reaches M) <= 1/M (Ville). Bootstrap (own scores, mean removed, 3000 paths): series with no epoch below -b (188/256 and 140/240): largest hit rate 4.8% and 4.3% (1/M = 5%).
- Correction to my first draft: "1/M + P(gap)" is NOT a bound. Conditioning on no gap raises the mean of x, so a strategy that earns pennies and gives them back in rare large losses is promoted much more often than 1/M before its first gap (bootstrap: 70% against 5%). The valid statement with gaps is P <= (1 + delta)^n / M, delta = kappa E[(-x - b)^+] (held in all series, vacuous in 5/256 and 32/240). For series with at least one epoch worse than -b the median hit rate is 6.5-8%.
- Why gaps exist: day 36 and day 162 of the window, every pool was off its reference for 10-50 minutes (ETH/USDT 0.05% by up to 29.5%, ETH/WBTC 0.3% by 16%): a loss with no swap to stop. About 2 such days in 181, enough to put an epoch beyond b in about 40% of series.
- T4 (capacity bound on a tail event): NAV loss <= w0 * M * |x|. With w0 = 1% and M = 20 that is 20% of NAV at the cap, so 2.0% of NAV for the worst epoch observed (-9.9%, ETH/WBTC 0.3% re-centre +-2%). The cap M and w0 are the depositor's real protection against the tail; the statistical test is not.
- Promotion therefore cannot certify absence of tail risk. A sleeve whose NAV loss under a stress move (price excursion of 10-30% vs the reference) exceeds a loss budget should have its weight capped at budget / stress loss per unit; not built.
- Stop levels: the 1% stop left worst epochs of -7.6%; with 0.5% they are -9.4% worst, all on gap days. The stop only removes liquidity (no swap), so it works off the reference. The stop hurts the tightest stable band (+-0.05%: +2.24% -> -3.16% APR); tune stop per width.

### 7.3 What counts as a win
Two judges on the same 14 pools x 256 runs: lane H (oracle judge, direction removed; stables: truth) and lane U (raw excess of the position's value over the twin, what a depositor holds).
Lane H wins 34, lane U wins 7, both 7 (all static stable bands). Dual gate (lane H win and raw excess >= -2% APR): 24 of the 34 survive; it removes strategies that bled 2-15% a year unhedged (ETH/LINK range-order and re-centre, parts of USDC/cbBTC). By family (runs / H wins / U wins / dual): static 56/13/6/12, recentre 64/9/0/4, rorder 38/5/0/2, protect 26/3/1/3, cexprotect 24/2/0/2, trend 24/2/0/1, vol 24/0/0/0.
Proposed rule (the product owner's call): promote on lane H, require raw excess >= -2% APR over the trailing window (dual gate); offer depositors two share classes, hedged-judged (skill lane: curators' directional exposure is theirs to hedge, low cap) and plain-judged (only wide bands and stable bands win; high cap). Risk-tiered share classes had 0 hits in the directory screen.

### 7.4 Robustness
- Within the window (240 runs, halves of 90 days): winners selected on the first half (truth t >= 2) are positive in the second half 59% of the time against 23% for all strategies; selecting on the second half and scoring the first, 96% against 35%. Mean out-of-sample APR of the selected: -0.7% (first to second), +5.2% (second to first), against -11.1% / -9.6% for all. Persistence is real and modest, not strong. By family: vol selected 3, positive 0 (-22.6% OOS); static 9/17 positive.
- A different regime (2025-04-30 to 2025-10-27, ETH +130% from $1,798 to $4,120, BTC +21%; real block timestamps, Binance 1s, 0 missing seconds; same engine, stop 0.5%, oracle judge):
  - ETH/USDC 0.3%: no hedged winners at all (the falling window had 8+ with t up to 6.5): static -2 to -3.6, re-centre -1.6 to -78, range-order -5 to -33. The twin earns +1.1%.
  - WBTC/USDC 0.3%: 11 hedged winners (re-centre / range-order / trend +-10% +8.2% APR, t 10.1; oracle judge +5.8, t 7.6), 0 unhedged winners (raw +0.3 to +5.6, t <= 0.6), as in the falling window.
  - WBTC/USDC 0.05%: none (also none in the falling window).
  - USDC/cbBTC 0.3%: inactive (753 segments in 178 days), not informative.
  Not run: ETH/USDC 0.05% and ETH/LINK in that window (fetch unfinished), other chains.
- So: the fee-tier effect (no winners at 0.01-0.05%) holds in both regimes; 0.3% winners are pool-specific (WBTC/USDC persists, ETH/USDC does not); no unhedged winner appeared outside the stable pools in either regime.

### 7.5 CanaryHook now matches the research
- Betting rule: CanaryMath.betStep, unclipped and floored (the old clipScore/wealthStep remain for reference); fee base uses the unclipped dollar excess.
- Stop: stopSleeve(id), callable by anyone once a candidate's running excess is below -stopLoss; withdraws all positions (no swap, works off the reference), scores the sub-epoch (wealth, fee, freeze/slash). Sleeves carry twin/incumbent baselines per sub-epoch.
- Checkpoints: afterSwap checkpoints on the first swap after each new oracle round, skipped while the hook is acting, and never blocks a swap if the oracle reverts or is stale (tested).
- Bug fixed: the settle loop reset the incumbent's running score before candidates were compared with it, so candidates were never benchmarked against the incumbent. Test: a candidate that only copies a strong incumbent now earns 1 wei of excess (5.09e15 before the fix); the test fails with the fix removed.
- ChainlinkRefOracle: Chainlink feed -> sqrt price X96 with decimals and inversion, non-positive answer = no reference; tested against exact values.
- IHooks is no longer inherited (six dead stubs removed): CanaryHook has 332 bytes of margin under EIP-170.
- Tests: 141 pass (fork test excluded; 4 of 5 pass, one times out on the free RPC). New: betStep unit/fuzz (floor with gap term, no-gap false-promotion rate), stop (withdraws, scores, cuts wealth, candidates only, works off the reference), checkpoint cadence and never-blocked swaps, incumbent benchmark, adapter values.

## 8. Decisions and the stress cap (2026-11-18)

### 8.1 What counts as a win (decided)
Promotion needs the hedged win (lane H) **and** the dual gate (raw excess vs the twin not below -2% APR). Two share classes:
a hedged-judged skill class with a low cap, and a plain-judged class that high-cap bands can win. In the 12-pool replay this
keeps 24 of the 34 hedged winners. **Built in `CanaryHook`:** param `rawFloor`; the twin's raw return is accumulated
(`accTR`), and an epoch at the wealth cap counts toward promotion only if `raw return - twin raw return >= -rawFloor`. The two
share classes are two deployments with different `mCap` / `rawFloor` / `stressBudget`, no extra code. Room was made by moving
ECDSA recovery into the meter module (`ICanaryMeter.recover`). Tests: `CanaryGate{Off,On,Laggard}Test` (a laggard reaches the
cap and gets no credit; with the gate off it does). 145 tests pass; hook margin 16 B (tight: the next hook feature needs a
further split).

### 8.2 Stress-capped weight (built)
A price gap cannot be stopped, only sized for. A candidate's weight is capped so a gap of G (default 20%) costs the pool at
most a budget of NAV: `w = min(w0 * W, budget / stressLoss)`, with `stressLoss` = the sleeve's own hedged loss over the gap
from the last checkpoint (principal only, delta fixed at the checkpoint, worst of up and down). The own loss is an upper bound
on the loss versus the full-range twin, so the cap is conservative. The incumbent takes the freed weight.

Stress loss, fraction of the sleeve's NAV (no fees; this is what the cap divides by):

| range half-width (log price) | G = 10% | G = 20% | G = 30% |
|---|---|---|---|
| 0.002 | 4.8% | 9.5% | 14.0% |
| 0.05 | 3.6% | 8.3% | 12.8% |
| 0.2 | 1.3% | 4.3% | 8.8% |
| 0.8 | 0.3% | 1.1% | 2.7% |

The 9.5% for a tight range at G = 20% matches the worst epoch seen in the replay (-9.9%). With a budget of 0.5% of NAV in a
20% gap, a tight candidate tops out at about 5% of the pool; a wide one reaches the full w0 * M. Promotion is unchanged (it is
decided by wealth, not weight), so a tight winner can still be promoted; after that it is the incumbent and depositors have
the notice period and in-kind exit.

Code: `ICanaryMeter.gapLoss` (pure, in the meter module so the size-limited hook only makes one call),
`CanaryHook._candW` (params `stressGap`, `stressBudget`; budget 0 turns it off). Test: `CanaryStressCapTest` (a one-bucket
candidate held at 0.405% = budget / 9.88% loss; a wide one keeps w0; the incumbent receives the rest). 142 tests pass
(fork test excluded). Size: `CanaryHook` is 13 B under the limit; `key` is no longer a public getter to make room.

## 9. Why the 0.01% / 0.05% volatile pools have no winners, and what a dynamic fee does (2026-11-18)

Scripts: `lab/real/pools/flow.py` (per-swap LP markout at the reference mark, fee counterfactual), `judge.py` env `FEEFAC`
(per-segment fee multiplier from flow.py `DUMP`). Summaries: `sum_ethusdc500_dyn.json`, `sum_ethusdt500_dyn.json`.

**Perfect-foresight ceiling (base fees).** For every strategy in the 0.05% pools, the best possible daily on/off timing beats
the full-range twin by at most 0.5% APR (ETH/USDC, ETH/USDT, WBTC/USDC), 2.2% in ETH/WBTC. So no timing signal can create a
winner there; the pool has no surplus to win.

**Where the surplus goes.** Per $ of in-range liquidity (181 days): ETH/USDC 0.05% fees +2.28%, LP markout -2.55%, net -0.27%;
ETH/USDT 0.05% -0.72%; WBTC/USDC 0.05% +0.26%; ETH/WBTC 0.05% +0.02%. At 0.3%: ETH/USDC +1.44%, ETH/USDT +2.01%,
WBTC/USDC +1.13%, USDC/cbBTC +1.41%, ETH/WBTC +0.28%. Net > 0 is necessary for winners but not sufficient (ETH/USDT 0.3% has
+2.0% and no winner). The adverse selection is almost all in swaps that trade against the pool's deviation from the reference
(85-90% of swaps, ~92% of volume). (ETH/WBTC 0.01% and the WBTC pools' dynamic-fee model are unreliable: the first-order model
breaks on noisy cross-pair deviations; not used.)

**Dynamic fee** `max(base, a*|pool - feed|)`, charged only on swaps that correct the deviation (observable in beforeSwap),
tested with a Chainlink-style feed (0.5% deviation / 1h heartbeat, 5 s sampling) so a lagging feed is not flattered:
ETH/USDC 0.05% net -0.27% -> +0.66% (a = 0.5); ETH/USDT 0.05% -0.72% -> +0.98%. Retail swaps the rule would surcharge by
mistake (feed lag): 5.6-5.8% of volume, counted as lost. With an exact mark the gain is +1.3 / +2.2 points, so the feed's
resolution costs about a third. First-order model (arb size proportional to deviation; retail unaffected otherwise); a real
test needs a live pool.

**Result in the strategy replay** (fee gain added as extra fee income, proportional to in-range liquidity): the full-range
twin's hedged APR goes ETH/USDC -0.70% -> +1.06%, ETH/USDT -0.94% -> +5.31%, **but hedged winners stay at 0 in both**. Every
active strategy is still below the twin (static 0.1 -7.1% -> -8.0%; protect/cexprotect about -1% to -5%). The twin captures
the surcharge as a passive full-range LP; active strategies lose to their own costs (re-ranging conversions, gas, out-of-range
time), which at a 5 bp fee a pool does not pay for.

**Conclusion.** The missing winners in the 0.05% tiers are not a lack of surplus that a fee fixes: a dynamic fee makes the
pool profitable for passive LPs (a depositor-side gain) but does not create active-management edge. Canary's selection is then
doing the right thing there (the incumbent stays). Canary should be pointed at pools where a candidate can pay for itself:
0.3% volatile pools and stable pools. The dynamic-fee lever is a separate, depositor-facing feature (not built; needs an
oracle read in beforeSwap, +~10k gas per swap, and the hook has 16 B of size margin).

## 10. Attempts to create winners in the 0.05% tier (2026-11-18)

- **JIT lane** (`lab/real/pools/jit.py`): hook adds a tight position in beforeSwap and removes it in afterSwap on swaps classified
  as non-arbitrage. ETH/USDC 0.05%: retail swaps are small (median $680, p90 $4.1k, p99 $20k), so even with a perfect
  classifier and zero gas the take is at most 5.4% APR gross on $1M, 0.35-0.95% once a swap-size floor pays for gas, and with the
  0.5% feed classifier it is negative. Not viable.
- **Fee policy as a scored candidate** (`ab.py`): candidate policy `max(base, a|feed m|)` governs a random share of swaps (unbiased
  coin, as block-hash parity would give), score = LP net per volume at the reference mark. True effect +2.45 bp of volume
  (+0.93 pts APR). After 181 days: share 5% gives t = 1.2, share 20% gives t = 1.8 (P(t>2) = 0.41). A swap-level A/B cannot
  certify this effect inside half a year at a small share, so a fee policy cannot *earn* weight by measurement here; it has to
  be a bounded, depositor-chosen setting (cap on a and on the fee, notice period, in-kind exit).
- Pools still being added: WBTC/USDT 0.3%, ETH/DAI 0.3%, ETH/cbBTC 0.3% (fetch in progress). The 1% tier has almost no activity
  (ETH/PEPE 231, ETH/USDC 127 swaps per 50k blocks).

## 11. Two more 0.3% pools (2026-11-18)
Same 181-day window, same configuration. WBTC/USDT 0.3% (25,333 segments, twin +1.30% APR hedged): **8 hedged winners** (recentre 0.2 and
rorder 0.2 +5.5% APR t 2.5; rorder 0.1 +4.4% t 3.3; static 0.3 +4.2% t 2.8), none unhedged; 3 pass the dual gate. ETH/DAI 0.3% (twin -0.14%): no
winners, hedged or unhedged. ETH/cbBTC 0.3% excluded: its liquidity reconstruction ratio was 9.74 (others 0.997), so the history is wrong.
Running tally of 0.3% volatile pools in the falling window: winners in ETH/USDC, WBTC/USDC, USDC/cbBTC, ETH/LINK, WBTC/USDT (5);
none in ETH/USDT, ETH/UNI, ETH/WBTC, ETH/DAI (4). No winners in any 0.01% / 0.05% volatile pool (6 pools).

## 12. Pool scope, fee policy timing and judge resolution (2026-11-18)

Scripts: `lab/real/pools/pool_scope.py` (table), `judge.py` env `ORCMINV` / `ORCMAXD` (trigger-size floor with a poker fallback). Summaries
`sum_*_t20k.json`, `sum_*_t100k.json`.

### 12.1 Pool scope (falling window, 181 days; stop on)
| pool | tier | fees $/day | median swap $ | twin APR | hedged winners / pass dual gate / unhedged | rising window |
|---|---|---|---|---|---|---|
| ETH/USDC | 0.3% | 13,928 | 2,881 | +1.5% | 4 / 1 / 0 (8 without the daily stop) | **0** |
| ETH/USDT | 0.3% | 13,877 | 2,114 | +1.7% | 0 / 0 / 0 | not run |
| WBTC/USDC | 0.3% | 2,778 | 3,091 | +1.3% | 10 / 7 / 0 | **11** |
| WBTC/USDT | 0.3% | 2,347 | 2,046 | +1.3% | 8 / 4 / 0 | not run |
| USDC/cbBTC | 0.3% | - | - | +1.4% | 13 / 5 / 0 | 4 (inactive then) |
| ETH/LINK | 0.3% | - | - | +1.0% | 12 / 3 / 0 | not run |
| ETH/UNI, ETH/WBTC, ETH/DAI | 0.3% | - / - / 952 | | +2.6 / +0.3 / -0.1% | 0 / 0 / 0 each | not run |
| ETH/USDC, ETH/USDT, WBTC/USDC, ETH/WBTC | 0.05% | 1,909 / 4,056 / 890 / - | 637 / 1,293 / 667 | -0.7 / -0.9 / +0.1 / 0.0% | 0 (one unhedged: ETH/USDT protect 2) | WBTC/USDC 0 |

Reading: winners are pool-specific, not tier-wide. WBTC/USDC 0.3% is the only pool with winners in both windows. ETH/USDC 0.3% is the
biggest by fees but its winners depend on the regime and on not using the daily stop (the stop halves them: 8 -> 4). A positive twin
APR does not predict winners (ETH/UNI +2.6%, ETH/USDT +1.7%: none).

### 12.2 Fee policy timing
The dynamic-fee flag is immutable at pool creation (the fee itself can change: `updateDynamicLPFee`, or a `beforeSwap` override). So "v1 or
later" is a creation-time choice: create Canary's pools with the dynamic-fee flag in v1, start with the policy in shadow mode, enable by
a bounded curator proposal with notice. Nothing in `CanaryHook` assumes a static fee (all fee maths reads fee growth). Needed in v1:
`updateDynamicLPFee(key, base)` once at initialization (the hook is the only allowed caller), and returning the base fee as the override in
shadow mode (otherwise a dynamic pool charges 0). External evidence is mixed: Uniswap's docs ship an oracle/volatility dynamic-fee hook
pattern; the empirical studies we found report gains that vary by pool (one found no improvement for UNI-WETH); aggregators must simulate
`beforeSwap` to quote a hooked pool, and 0x has published criticism of hooks that quote one price and settle another, so the fee must be a
pure function of state the router can reproduce (spot, feed round, direction), which ours is.

### 12.3 Judge resolution
Mainnet Chainlink ETH/USD and BTC/USD feeds update on 0.5% deviation or 1h heartbeat (secondary sources agree; verify on data.chain.link
before relying). A 0.25% feed is not a standard feed. Over the three volatile 0.3% pools that have winners (ETH/USDC, WBTC/USDC,
WBTC/USDT; 22 truth winners):

| | 0.5%/1h | 0.25%/1h |
|---|---|---|
| rank agreement with truth (3 pools) | 0.87 / 0.80 / 0.94 | 0.94 / 0.96 / 0.98 |
| winners found | 12 of 22 (55%) | 18 of 22 (82%) |
| false alarms | 0 | 0 |
| checkpoints per day | 36 / 22 / 21 | 72 / 36 / 35 |
| gas per day at 5 gwei, ETH $1,800 (658k gas each) | $129-215 (1.5-5.4% of the pool's fees) | $204-427 (3.1-8.7%) |

(The earlier 0.97 median rank agreement pooled the stable pools in; for the volatile pools it is 0.80-0.94.) The feed judge errs by
omission, not commission: no false promotions in either setting; the missed winners are the weaker ones (truth APR 4.5% / t 2.8 vs 5.6% /
t 4.8 for those found) and are mostly judged positive but under t = 2 (8 of 10), i.e. slower, not wrong.

A trigger-size floor (only a swap of at least $20k or $100k takes the checkpoint, a poker after 6h otherwise) makes it worse: rank agreement
falls to 0.22-0.78 for the $100k floor and the poker takes 55-60% of checkpoints; delays reach hours. Do not delay checkpoints to save gas;
pay for them instead (poker tip, or fund from fees).

## 13. Pool scope decision: all pools (2026-11-18)
Decided: every pool is in scope; selection is by performance (a candidate earns capital only where it wins), not by a pre-screen. Consequences, per pool class:
| class | pools (measured) | what Canary does there |
|---|---|---|
| winners expected | 0.3% WBTC/USDC, WBTC/USDT, USDC/cbBTC, ETH/LINK; ETH/USDC (regime-dependent); stable pools | full mechanism: candidates, judge, promotion, dual gate |
| no winners measured | 0.3% ETH/USDT, ETH/UNI, ETH/WBTC, ETH/DAI | incumbent holds; safety layer (stop, stress cap, in-kind exit) still applies; candidates may appear and are scored |
| no winners, negative passive economics | 0.01% / 0.05% volatile pools | incumbent holds + bounded dynamic fee (created with the dynamic-fee flag in v1; shadow mode first) |
Cost that scales with pool count: each pool runs its own checkpoints (658k gas each at two sleeves; 21-36 per day on the 0.3% pools at a 0.5%/1h feed), so the
gas per day is per pool and should be paid by that pool's fees (1.5-5.4% of fees at 5 gwei, ETH $1,800). Pools with low fee revenue (e.g. ETH/DAI, $952/day)
cannot afford a per-swap checkpoint: they need a throttle/poker design (open). Pairs need a reference feed: not yet verified per pair.

## 14. Round 2 (2026-11-18)

Regime windows, many-candidate false promotion (b must be at least the stop level), the fee-budget checkpoint gate, the per-pair feed table, the fee policy across windows and the stop and stress-gap sweeps are in `CANARY_RESEARCH_ROUND2.md`. It supersedes the section 12 claims about a single 181-day window and the 12 of 22 judge resolution (now 71 of 109 over three windows).
