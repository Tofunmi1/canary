# StableBand: the one shape that made money (saved 2026-11-30)

`src/periphery/StableBand.sol` is the only strategy in the replay that cleared every gate on a pegged pair. It
cleared them by doing nothing: one static band, opened once, never moved. On USDC/USDT it beat full range by
**+1.5 to +2.2 points a year** with zero re-centres, and a stop at 50 bp would never have fired, on both fee
tiers, in both halves of the window.

That is a real edge and a small one. It is below cash rates, it dies above about $10M, and a depeg
takes back years of it in a day. This file says so up front.

## What it does

- **Opens one range** at the feed tick, sized from what the sleeve holds.
- **Never re-centres, never resizes, never swaps.** The band is the position.
- **Pulls** if the pool is pushed more than `guardTicks` away from the feed. It waits; it does not quote at the
  pushed price.
- **Stops for good** if the *feed* walks more than `stopTicks` from the centre. On a pegged pair that is a depeg.
- **Re-enters** only after `reenterAfter`, only if the feed is back within `reenterTicks` of the centre, and only if
  the pool is honest about where it is.
- **Only the curator** can re-centre, by `configure()` or `reset()`. Neither happens on its own.
- **Stops at the cap.** Sizing is cut to `maxUtilBps` of `positionLimit().cap` before the band is placed, and
  trimmed again after, because the cap depends on the shape of what stands. Money over the cap stays idle.

The feed is the reference, not the pool. A pool can print a bad tick; the feed cannot be pushed by a swap.

## The evidence

180 days of real v4 USDC/USDT swaps, tick spacing 1, two fee tiers, exact per-tick liquidity reconstructed from
`ModifyLiquidity` events (reconstruction checked against `feeGrowthGlobal`: ratio 0.999/1.000 and 0.950/0.984).
$1M position, 0.1 bp of notional plus $5 gas per action. Excess APR over the full-range twin, hedged to fair price:

| band | 0.0007% pool | 0.0008% pool |
|---|---|---|
| full range (the baseline) | — | — |
| **±5 bp** | **+2.24** | **+1.45** |
| **±10 bp** | **+2.17** | **+1.50** |
| ±20 bp | +1.34 | +1.19 |
| ±50 bp | +0.63 | +0.63 |
| re-centre ±5 bp (1,586 / 1,076 moves, costs dominate) | −2,876 | +731 |
| re-centre ±10 bp (1,555 / 1,050 moves, costs dominate) | −14,210 | −1,813 |
| range-order ±10 bp (2,531 / 1,962 moves) | −1,325 | −1,275 |

- **Both halves positive, out of sample.** ±5 bp: 1.99% then 1.94% (0.0007% pool). ±10 bp: 1.75% then 1.99%.
- **Daily excess t 6.5–11; block-bootstrap 90% CI excludes zero.** The two pools are the same window at two fee
  tiers, so they are not independent evidence (daily correlation 0.94).
- **Worst day −0.02%.** The window contains a one-block excursion to 1.052 in the pool and no sustained depeg. The
  band held through it; the feed never moved.
- **Every dynamic alternative lost.** Re-centring loses because stablecoin excursions mean-revert: it buys high and
  sells low. The range-order strategy is a regime bet and was negative in the rising window.

Source: `../research/lab/real/out_stable7.txt`, `out_stable8.txt`, `stable_oos.py`,
`../research/CANARY_NOVELTY_WRITEUP.md` §6.

## Return and capacity

The fee pool is fixed, so the edge is diluted by size. ±5 bp band:

| position | excess APR |
|---|---|
| $100k | +2.45% |
| $1M | +1.96% |
| $10M | +0.85% |
| $50M | +0.28% |
| $200M | +0.09% |

At $1M this is about **2% a year**, less than cash has been paying. It is a yield strategy for money that has to sit in
stablecoins anyway, not a way to beat cash. Above roughly $10M it is not worth the gas and the operational risk.

## The tail

- A tight band is already almost out of the weak token after a small move. At ±10 bp, a 50 bp feed move leaves the
  sleeve holding nearly all of one token; the loss to par at the stop is roughly `stopTicks - halfTicks`, not the
  full move. The stop caps a slow bleed.
- **It does not cap a gap.** A one-block 5% depeg costs about 5% of the sleeve: roughly four years of yield. March
  2023 (USDC to $0.88) would have cost far more than the strategy ever earned.
- There is no guaranteed exit. The band can be pulled only if the pool is within the guard; a broken pool means
  waiting, and the position is worth whatever the market says when it reopens.
- No MEV, no gas-market, no idle-yield modelling. One window, two pools, one peg.

## Where it belongs

**In the pool's configured baseline, not in a fee-earning sleeve.** The score's yardstick is full range alone
(`_benchReturn`), so the band's excess does NOT cancel against it: on a pegged pair a tight band beats full range and
makes money, and under `x = min(h - h_full, max(h, 0))` that is a gain earned with no management at all. That is the
known cost of the 2026-12-01 score change, pinned in `test/Flaws.t.sol`. It is exactly why the band should not sit in
a fee-earning sleeve: its record would grow and pay a curator for having chosen a range once. So the honest
deployment is: the pool deployer sets a static band as the incumbent for a stable pool, through the same timelocked
parameter lane as any other baseline change, and it earns no curator fee. The contract here exists so that band can
also be run directly, and so the behaviour (guard, stop, cap) is testable rather than implied.

The score formula does not change. A static band is not advanced alpha, and nothing here says the score can tell a
band from a manager.

## See also
A second deployment of the same contract, wide (+-20%) on WBTC/USDC 0.3%, is in `docs/WIDE_BAND.md`. It is a
different product (BTC beta), not a second both-lane winner.

## Running it

```solidity
StableBand sb = new StableBand(hook, manager, oracle, poolId, tickSpacing);

// once, by the sleeve's curator. on a 1 bp USDC/USDT pool:
sb.configure(id, StableBand.Config({
    halfTicks: 10,        // +-10 bp
    guardTicks: 30,       // pool more than 30 bp (0.3%) from the feed: pull
    stopTicks: 50,        // feed more than 50 bp from the centre: stop
    reenterTicks: 10,     // only come back inside the band
    reenterAfter: 30 minutes,
    maxUtilBps: 9_950
}));

// a keeper on a slow beat. almost every call does nothing (and reverts NothingToDo)
hook.run(id, "");
```

A first open costs about 565k gas and a session with nothing to do about 52k, because it reverts (measured in
`test/examples/StableBand.t.sol`). The open fits inside the 900k automatic-run budget, but there is no reason to switch auto-run on: the band does not
react to price.

## Tests

`forge test --match-contract StableBandExample -vv --gas-limit 18446744073709551615` — 9 tests:

1. one band opens and a second session does nothing
2. the band never re-centres when the price walks
3. the pool leaving the feed pulls the band; it returns on the same band after the wait
4. a feed drift stops it; it stays stopped until `reset`
5. `configure` is the only way the centre moves
6. the cap is respected and the rest stays idle
7. who may do what, and which configs are rejected
8. gas
9. a random-market fuzz where the only allowed reverts are the strategy's own

## What would falsify it

- A sustained depeg inside the window (the current one has none).
- A second independent window where the excess is not positive in both halves.
- Realised capacity below the table once the band's own liquidity changes the fee split (the replay adds the
  position's liquidity, but not its effect on other LPs' behaviour).
- A pool where the feed and the pool disagree often enough that the guard costs more than the band earns.

## Limits

One 180-day window; two fee tiers of the same pair; no depeg of consequence; fees only, no yield on idle; no MEV or
gas-market modelling; the score credits range choice only as far as the band beats full range in money, and nothing
here separates that from luck.
