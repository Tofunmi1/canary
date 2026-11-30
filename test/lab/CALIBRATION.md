# Does the lab reproduce reality? Pass marks, written BEFORE the first replay (2026-11-30)

Data: Uniswap v3 USDC/WETH 0.05% pool, 8 whole days picked by rule (`data/fetch.py`). Replay: the pool's state at
the start of the day is rebuilt in a plain v4 pool (same fee, same tick spacing, no hook), then every real swap and
liquidity change is applied in order.

| what is compared with the real chain | pass |
|---|---|
| tick after every swap | equal, or 1 apart on at most 0.1% of swaps |
| sqrt price after every swap | relative error at most 1e-9 |
| active liquidity after every swap | exactly equal, except swaps whose tick differs |
| fee growth inside each of 6 ranges over the day (real = after the protocol's share) | within 0.1% |
| fee growth of the whole pool over the day | within 0.1% |
| token amounts of the 6 ranges at the end | within 1e-6 relative |

A day that fails any line is not used for strategy results until the cause is understood. The pass marks do not move.

What passing does NOT show: how traders would have behaved had a strategy's liquidity been there. That is a
modelling choice, so strategy replays are reported under two of them (see README).

## Results (2026-11-30). Everything above this line is as written before the first run, unchanged

57,820 real swaps over the 8 days.

**Blind replay** (every trade replayed as "this much in", which is all the first plan used): price, liquidity, fees
and amounts pass on all 8 days (price within 1e-11, fee records within 0.005%). The **tick line fails on 6 of 8 days**:
0.10% to 0.33% of swaps are one tick off, against 0.1% allowed.

* first theory, "the failing swap was really an exact-output trade": **tested and wrong** (explained 0 of the mismatches
  on the days checked, replaying just that swap the other way)
* cause: a swap log doesn't say how the trade was asked for. Replaying an exact-output or price-limited trade as
  exact-input leaves a rounding sized price difference that then PERSISTS, and some later swap ends that close to a
  tick edge

**Rebuilt replay** (`calibrate.py --exact`): each swap is tried as exact input, exact output, then price limited, and
a form is accepted only if price AND both token amounts equal the chain's to the wei. 57,803 of 57,820 match exactly
(the other 17, all on day 3, run blind). **All 8 days pass every line.** This uses the log to choose the form; it is a
reconstruction check of the engine and data, not a prediction.

## The lab's copy
Strategies run in a copy with the tokens swapped round (WETH first) and v4's protocol fee set to take the real pool's
quarter. Two tests hold it to the same standard on the committed stretch (`LabHonesty.t.sol`): with nobody in it the
price stays within 1e-8 of the real one, and fee records inside 6 ranges are within 0.1% of what real LPs earned.
It replays blind (it has to: with a strategy present the real trade form cant be matched anyway).
