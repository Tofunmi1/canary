# Held band: one transfer test, fixed before downloading the holdout

Written 2026-12-03. The existing winner is a passive ±15 bp band on Ethereum USDC/USDT 1 bp. This test asks whether
that same shape transfers to a different pool in a non-overlapping period. No active or volatile strategy is being tested.

## Candidate and data

- Arbitrum One (42161), Uniswap v4 `PoolManager` `0x360e68faccca8ca495c1b759fd9eee466db9fb32`.
  Native USDC / USDT0, fixed fee 100 pips (1 bp), tick spacing 1, zero hook. Pool ID
  `0x20354cf3a44f2980f9fd205b7ed4418fee7ebf82a925c7d3c5d1565eb9831484`.
  Only the pool's identity and whether it existed were checked before this plan; no volume, price path or return was used.
- 180 complete UTC days: `[2025-11-20 00:00, 2026-05-19 00:00)`. Daily marks use the last block strictly before
  each UTC boundary. This ends before the May 20 start of the old 256-run sweep and the June 4 start of the 1 bp replay.
- Start with **$100,000** of the required tokens, the lab's default capital. Open **once**, on the opening pool tick
  ±15 ticks, and hold through to the end (no guards, re-centres, swaps, hedges, reinvestment or external yield).
  Compare to the actual min/max usable v4 tick range at equal capital, and to holding the **band's initial token mix**
  at equal capital. Do not restart at the midpoint. No other width, date, pool or capital will be substituted.
- Value deposited principal and uncollected fees in USD, using historical Ethereum Chainlink USDC/USD and USDT/USD
  marks (USDT is the underlying of USDT0). Repeat with Arbitrum Chainlink USD marks as a cross-check. Use only rounds
  already available at the boundary block and no older than 48 hours; missing or stale marks invalidate the test.

## Accounting and pass rules

- Charge both LPs $5 plus 1 bp of notional at entry and again on exit. The holding benchmark starts with its
  tokens and pays no costs. No fee charged by Canary or its curator is included: this is a passive range replay.
- Reconstruct initialized ticks and depth from the opening on-chain snapshot, then replay liquidity updates and swap
  segments in log order. Split only realized swap LP fees (net of protocol cut) as `L_own / (L_pool + L_own)`;
  exclude donations from returns. For each benchmark, simulate its liquidity alone against the same history.
- Data gate: require the reported tick and active liquidity to reconcile on every swap and the final price, tick,
  active liquidity and fee settings to agree with the closing snapshot. Require reconstructed gross input to match to
  within 0.1% in aggregate and on at least 99% of swaps within 1% or 3 raw token units, whichever is larger.
  Report missing data or failed reconciliation instead of treating it as a loss or silently dropping trades.
- **PASS** only if the net USD return is positive overall, beats **both** benchmarks by at least **0.25 percentage
  points/year** over all 180 days (simple annualization), and beats both in **each** 90-day half. On the daily paired
  net returns, require a Newey–West t-statistic of at least **2** against each benchmark, using 7 days of lags.
  Require all of the above with both price sources. Also require positive whole-window excess vs both benchmarks
  after cutting the band's earned fees in half (leave the benchmarks unchanged). These are decision thresholds, not a
  claim of statistical certainty on future returns.

This holds the historical swap path fixed. Added liquidity could have changed execution or attracted different trades;
the fee haircut is sensitivity, not a model of that change. Report fee capture and time out of range, and show the loss
on a hypothetical 5% break in the peg from entry. These are research results, not evidence about Canary's admission
margin, guard behavior, hook costs, deployability or skill at choosing strategies.
