# Manager comparison: results (2026-11-30)

Rules in `PREREG.md`. Run: `./test/compare/run.py <log dir>` (about 10 minutes). 20 recorded days, 79 periods.
Depositor result in basis points of the fund against leaving it all in full range.

| scenario | Canary | fixed 1% each | same money, split equally | same money, chase | equal 20% | chase 20% |
|---|---:|---:|---:|---:|---:|---:|
| A (bad managers) | +10.81 | -2.69 | -2.36 | +13.28 | -13.62 | +122.57 |
| B, invented 1bp/day | +10.84 | -2.50 | -2.18 | +15.83 | -10.12 | +127.20 |
| **B, invented 5bp/day** | +11.01 | -1.72 | -1.81 | +17.11 | -7.03 | +133.41 |
| B, invented 20bp/day | +17.02 | +1.26 | +0.59 | +25.38 | +4.90 | +112.21 |

All four pre-written rules pass and the script prints "Canary's growth adds value". **That line is wrong. Rule 2 was
badly written:** it can pass without the good manager growing at all, and thats what happened.

## What really happened (primary, 5bp/day)
* the invented manager was **ahead of full range in 79 of 79 scored periods** (+98.8 bp of its money in total) and
  Canary took its wealth from 1.0 to **0.009**. Its depositors got +0.20 bp from it; a fixed 1% gave +0.96.
* Canary beat fixed 1% because it **shrank two losing managers**: wide -0.03 vs -3.24 bp, narrow -1.28 vs -11.56.
* the largest number is **momentum, +12.23 bp, 11.68 of it from three periods**: a direction bet that came off.
  It holds no positions, so its wealth cant move. Fixed 1% got the same.
* chasing the last days winner did better than Canary, mostly through that bet.
* promised in chat before the run: "against fixed 1% it must let the skilled manager grow enough to help depositors".
  **That failed** at 1bp and 5bp. It happened only at 20bp a day (about 73% a year, invented).

## Diagnostic (not part of the rules; code restored after, hash checked)
One check removed: "h > 0" (`x = h - yard` instead of `h - max(yard, 0)`). And a control added: the invented manager
with **no gain**, so a plain copy of what the passive money does (+0.03 bp from full range, i.e. nothing).

| end wealth | no gain (should NOT grow) | 5bp/day (should grow) |
|---|---:|---:|
| as built | 0.001 | 0.009 |
| without the check | **14.6** (peak 36, 16% of the fund) | 35.4 |

Without the check: 5bp run total +24.22 bp, 14.13 of it from the invented manager. But a manager that does **nothing
different from the passive money** also gets about 16% of the fund. **Neither version is right**: as built turns away
both, without the check both are let in.

Reading (not tested): the score compares with a price-hedged zero and with the average of four ranges; depositors are
compared with full range. The 2026-11-20 spec scored against full range (and the managers frozen opening position).
Against full range a copy would score about zero and an added gain would score as the gain.

## Also found
`test/IdleLoss.t.sol`: positions added after a period opened empty can lose with no loss of earned wealth.

## Limits
One ordering of 20 separate days that earlier lab work had seen. Managers dont game the rules. The invented manager
is invented. Methods other than Canary and fixed 1% are worked out from per manager returns, not run in the hook.
Manager fees off.
