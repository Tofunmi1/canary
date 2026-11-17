# Real v4 swap replay (2026-11-17)

Scripts: research/lab/real/ (fetch_swaps2.py, real_replay.py, feecheck.py, grid.py, scoring_truth.py, real_canary_B.py). Raw swap files are large and live in the scratchpad (regenerate with fetch_swaps2.py).

## Data
Ethereum mainnet Uniswap v4 PoolManager Swap events (Tenderly public archive gateway; publicnode only serves about 1 day of logs). Two real ETH/USDC pools, 180 days to 2026-11-17:
- 0.05% pool (poolId 0x21c6...ca27): 271,253 swaps, ETH 2129 -> 1817 (min 1513, max 2802), about 1,507 swaps/day, mean active liquidity 4.12e17, pool LP fee income about $1.6k/day.
- 0.3% pool (poolId 0xdce6...f78d): 66,001 swaps, ETH 2128 -> 1826 over 179 days.

## Method
5-minute bars (25 blocks, 12.045 s/block). Per swap: LP fee = input * lpFee / 1e6; the share of the swap's input inside a position's range is computed from the sqrt-price path (token0-in: 1/sqrtP; token1-in: sqrtP); our fee = fee * fraction * L / (L_active + L), L_active from the event's post-swap liquidity. Positions valued at the pool price with exact concentrated-liquidity maths. Rebalance cost 7.25 bp of traded notional + $5 gas, capital $100k. Strategies: full-range twin, re-centering ranges (+-2/5/12/25/50%), volatility-adaptive (k = 1.5/2.5/4/6), static ranges. 60-day windows every 10 days for the controller (12-13 windows, heavily overlapping).

## Fee model validation against the chain
On-chain change in feeGrowthGlobal over the 180-day block range vs sum(fee/L) from the events (0.05% pool): token0 265.76 vs 268.70 (pre-swap L) / 274.04 (post-swap L), ratios 1.011 / 1.031; token1 5.3795e-7 vs 5.5496e-7 / 5.4691e-7, ratios 1.032 / 1.017. The replay's income side reproduces the pool's real fee growth within 1-3%.

## Finding 1: no tested active strategy beat passive on depositor-relevant scoring
Annualised mean daily excess over the full-range twin, by scoring rule, and the actual outcome (total return minus twin total return over the period):
0.05% pool: twin total -6.5%.
| strategy | A per-bar hedged | B one hedge/day | C delta-matched benchmark | D raw vs twin | actual total | minus twin |
|---|---|---|---|---|---|---|
| recentre +-2% | -202.5% | -207.5% | -206.6% | -213.7% | -68.0% | -61.5% |
| recentre +-5% | -80.7% | -103.8% | -103.0% | -92.7% | -41.3% | -34.8% |
| recentre +-12% | -31.5% | -18.1% | -17.5% | -28.0% | -18.7% | -12.3% |
| vol-adaptive k=2.5 | -41.1% | -36.2% | -35.5% | -50.5% | -27.3% | -20.9% |
| static +-5% | -5.8% | -18.5% | -18.2% | -5.3% | -10.6% | -4.2% |
| static +-25% | -11.7% | -11.5% | -10.8% | +11.2% | -2.2% | +4.2% |
0.3% pool: twin total -5.8%.
| strategy | A | B | C | D | actual total | minus twin |
|---|---|---|---|---|---|---|
| recentre +-2% | +50.6% | -67.9% | -67.8% | -74.4% | -35.0% | -29.2% |
| recentre +-5% | +26.6% | -19.3% | -19.3% | -33.0% | -20.2% | -14.4% |
| recentre +-12% | +14.0% | -6.9% | -6.7% | -21.7% | -15.6% | -9.7% |
| vol-adaptive k=2.5 | +24.5% | -15.1% | -15.1% | -25.5% | -17.2% | -11.4% |
| static +-5% | +1.0% | -15.0% | -14.8% | -2.6% | -8.8% | -3.0% |
| static +-25% | +4.9% | -5.3% | -4.9% | +16.4% | +1.0% | +6.8% |
The only positive raw result (static +-25%) comes from holding less ETH in a falling market (beta), which the delta-matched score C correctly does not credit.

## Finding 2 (a flaw in my earlier scoring): the per-bar hedged score (A) is misleading
A hedges the market exposure every 5 minutes, which removes the loss a trending market inflicts on a position whose exposure shifts with price. On the 0.3% pool A said recentre +-2% beat passive by 50.6%/yr (and on 88-96% of days) while depositors lost 29.2 points against the twin. Scores B (one hedge per day) and C (delta-matched twin+ETH+cash benchmark) track the actual outcome in sign and size. The hook as built checkpoints at segment endpoints (intents and epoch boundaries) with delta fixed at the segment start, i.e. the B family, so the contract scoring is the right one; the earlier replays and the first real-data controller run used A and overstated active strategies. My earlier scoring comparison treated A as the truth, which this data contradicts.

## Finding 3: controller on real data under scoring B (60-day windows)
| pool | candidate | rule | avg weight | reached cap | vault effect bp/yr vs 100% incumbent |
|---|---|---|---|---|---|
| 0.05% | adapt | AIMD | 2.21% | 0/13 | -19.5 |
| 0.05% | adapt | BET | 0.31% | 0/13 | -4.4 |
| 0.05% | rugger | AIMD / BET | 2.15% / 0.25% | 0/13 | -360.0 / -70.7 |
| 0.05% | static3 | AIMD / BET | 0.03% / 0.26% | 0/13 | -2.8 / -9.3 |
| 0.3% | adapt | AIMD | 2.42% | 0/12 | -26.9 |
| 0.3% | adapt | BET | 0.34% | 0/12 | -3.1 |
| 0.3% | rugger | AIMD / BET | 2.40% / 0.27% | 0/12 | -247.4 / -67.7 |
| 0.3% | static3 | AIMD / BET | 0.03% / 0.28% | 0/12 | -0.9 / -9.5 |
No candidate earned capacity in either pool. The betting rule cost 4-9x less than AIMD for funding a negative-edge strategy and cut rug damage 3.5-5x. For comparison, giving a naive active curator 100% of capital lost 10-60 points against passive over the 6 months (table above).

## Caveats
One 180-day window, two pools, mostly choppy-to-falling ETH. Active-liquidity along each swap path approximated by the event's post-swap liquidity; liquidity changes between swaps ignored; bars from block numbers; cost and capital assumptions; a small strategy set (a better strategy may exist, for example hedged LP, other pools or chains, or different regimes); windows overlap. Fee income validated against feeGrowthGlobal on one pool only.

## Design implications (proposals, not applied)
1. The incumbent should be accountable too: default the incumbent to a passive full-range baseline so a vault is passive unless a curator earns capital over it.
2. Prefer the betting rule over AIMD (the hook already uses it).
3. Keep the hook's endpoint scoring; do not move to per-bar hedged scoring.
4. The example cannot rely on an active strategy beating passive on these pools; the strong real-data story is protection: naive curation lost 10-60 points vs passive in six months, while Canary leaves the vault within a fraction of a percent of passive.


## Correction 2026-11-17 (exact liquidity)
The replay above used the Swap event's post-swap liquidity. That is fine in aggregate for ETH/USDC (fee growth within 1-3%) but badly wrong for dense stable pools (400x to 48,000x too much fee growth). A segment-level exact model (research/lab/real/fetch_liq.py, segmentize.py, feecheck_exact.py) matches the chain's feeGrowthGlobal to 0.1% on ETH/USDC 0.05%. Re-run totals vs the twin on the 0.05% pool: recentre +-2% -61.9, +-5% -32.0, +-12% -13.4, vol-adaptive -13.3, static +-5% -4.2, static +-25% +4.1. Conclusions unchanged. The 0.3% pool was not re-run. See research/CANARY_NOVELTY_WRITEUP.md sections 5 to 7 for the stable-pair results.
