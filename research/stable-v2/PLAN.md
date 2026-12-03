# Better versions of StableBand: rules, written before the runs (2026-12-01)

Data: real v4 USDC/USDT 1 bp pool (spacing 1), last 180 days, exact per-tick liquidity (segmentized). This is a
different pool from the one StableBand was found on (0.0007%), so it is a second, independent check of the base idea.

Money $1M, cost 0.1 bp of notional + $5 gas per change. Everything is excess APR over a full range twin opened at the
same time ("points a year").

## What counts as better than static +-5bp / +-10bp
A version is **better** only if ALL hold:
1. Excess is higher than the better of static +-5bp and +-10bp **in both halves of the window**, not just in total.
2. It needs no more than 20 position changes in the window (every change costs, and changing lost badly before).
3. A one block 5% depeg costs it no more than static +-10bp does (about 5% of the position): better yield may not be
   bought with a worse tail.

A version that is only better on the tail (rule 3 clearly lower, e.g. half) while keeping 90% of the yield counts as
**safer**, listed separately.

## Rules about trust
* The first static results on this pool are the baseline. If static is NOT positive on this pool in both halves,
  the base idea is in doubt and nothing below counts.
* Candidates are only the ones listed in `variants.py` at the time of the first run. Added later = marked as added later.
* Widths tried are a small grid (2, 3, 5, 10, 20 bp). The best of a grid is biased up, so any winner is rerun on
  another pool (the 0.5 bp-spacing-10 one, or the 0.0007% one) before it goes anywhere.
