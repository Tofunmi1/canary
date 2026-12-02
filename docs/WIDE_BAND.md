# WideBand: the same band, run wide on a volatile pair (saved 2026-11-30)

`src/periphery/StableBand.sol` + `wideDefaults()` is a second deployment, not a second mechanism: one static band,
opened once, never re-centred, held through trends. On WBTC/USDC 0.3% a ±20% band beat full range by **+6.9% APR
hedged in the falling window and +4.3% in the rising window** (t 5.8 and 3.9). It is the only non-stable shape that
survives both regimes.

It is **not** a market-neutral yield. Unhedged, the same band beat the twin by +8.7 points in the falling window
and +0.3 in the rising one, with t 0.6 and 0.1: the fee edge is real, but the depositor's absolute return is
dominated by BTC's direction.
That is the whole trade-off, and it is why this is a different product from the stable band.

## Why this pool

Across all 256 runs, outside the stable pools only WBTC/USDC 0.3% keeps its sign in both windows:

| WBTC/USDC 0.3% | falling window | rising window | unhedged excess (fall / rise) |
|---|---|---|---|
| static ±20% | +6.92% (t 5.8) | +4.29% (t 3.9) | +8.69 / +0.29 (t 0.6 / 0.1) |
| static ±30% | +5.77% (t 6.9) | +3.41% (t 10.5) | +8.83 / −3.38 |
| static ±50% | +3.42% (t 6.9) | +1.79% (t 4.3) | +7.01 / −3.70 |
| range-order ±20% | +10.22% (t 5.6) | +4.88% (t 9.1) | −2.15 / −0.95 |

The same band on the other 0.3% pools flips:

| static ±20% | falling | rising |
|---|---|---|
| ETH/USDC 0.3% | +5.21% | −2.17% |
| USDC/cbBTC 0.3% | +5.88% | −16.11% |

So this is pool-specific, not a general "wide bands work" claim. The mechanism is the fee tier: WBTC/USDC 0.3% pays
enough that the full-range twin itself earns +1.1–1.3% hedged in both windows, and a wide band captures more of it
without giving up much to LVR. On 0.05% pools there is no surplus to capture at all.

Source: `../research/lab/real/pools/o_wbtcusdc3000.txt`, `o_wbtcusdc3000_bull.txt`,
`../research/CANARY_JUDGE_REPLAY.md` §6–7. The rising-window replay used a 0.5% stop and the falling window 1%; the
static bands stop 0–2 times, so the difference is small but not zero.

## What the contract does

`wideDefaults()`:

```solidity
halfTicks: 2_000,     // about +-20% (the replay's [0.8, 1.2] is symmetric in price, not in ticks)
guardTicks: 90,       // below the 1% session deviation limit: pull, do not quote a pushed pool
stopTicks: 3_000,     // about +36% / -26%: a regime latch, not a depeg stop
reenterTicks: 2_000,  // only come back inside the band
reenterAfter: 1 hours,
maxUtilBps: 9_950
```

The band opens at the feed tick, holds, and does nothing else. A trend is not a reason to leave a wide band, so the
stop is far away and latches until the curator calls `reset()`. The guard sits below the hook's session limit, so a
pool pushed away from the feed is pulled rather than quoted at a price nobody else is at.

The stop is not a hedge. It caps a slow regime break; a gap through it costs whatever the gap costs.

## Capacity

The wide band uses the whole sleeve: in the test deployment the stress cap is 9.47e18 against a 9e18 sleeve, so
nothing is left idle. The tight stable band, on the same sleeve, is cut to 5.41e18 by the same cap. A ±20% band
also spreads $1M over a far larger range than a ±10 bp band, so its own liquidity is a smaller share of the pool
and the fee dilution is smaller.

The replay does not compute a capacity curve for this band. The binding constraint is not size; it is that the
return is BTC beta. The fee edge is worth a few points a year; a 30% BTC drawdown is worth 30%.

## The honest comparison

| | stable band | wide band |
|---|---|---|
| pair | USDC/USDT | WBTC/USDC 0.3% |
| excess over full range | +1.5 to +2.2% (both lanes) | hedged +4 to +7%; unhedged +0.3 to +8.7 points (not significant) |
| what the depositor holds | stablecoins | BTC |
| capacity | dies above ~$10M | not the binding constraint at $1M–$10M |
| tail | depeg (gap, years of yield) | BTC drawdown (the whole position) |
| judge | both lanes, t 6.5–11 | hedged t 3.9–5.8; unhedged t ≤ 0.6 |

If the depositor wants dollars, the stable band is the product. If the depositor wants BTC exposure and a fee
kicker on top, the wide band is better than passive full range, and the evidence says it persists across two
regimes. It is not a substitute for the stable band and it is not a hedge.

## Where it belongs

The same place: the pool's configured baseline, not a fee-earning sleeve. The score's range-matched twin is the
same ±20% band, so the edge cancels in the sleeve score. It is range choice, set by the pool deployer through the
timelocked parameter lane, and it earns no curator fee.

## What would falsify it

- A third independent window where WBTC/USDC 0.3% static ±20% is not positive hedged.
- A longer unhedged window: the +8.7 / +0.3 point split is one bull and one bear half; a full BTC cycle is the test that
  matters, and this data does not contain one.
- A capacity curve that shows the band's own liquidity diluting the fee at realistic size.
- A regime where WBTC/USDC 0.3% fee income falls below LVR (the twin's +1.1–1.3% is thin).

## Limits

Two 180-day windows, one pool, one pair, no MEV or gas-market modelling, fees only. The replay's band is
`[0.8, 1.2]` in price; the contract's is symmetric in ticks, about `[0.819, 1.221]` at 2,000 ticks. The difference
is small but it is not the same position. The rising-window stop was 0.5% and the falling-window stop 1%.
