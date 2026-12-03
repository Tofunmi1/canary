# Manager comparison: set-up and pass rules

Written 2026-11-30, **before** the comparison harness existed or had produced any number. Dont edit the rules after;
add a dated note underneath if something has to change.

## Question
Does Canary's way of giving managers money leave depositors better off than simpler ways, and does it do more than
just keep them small?

## The world
* the 20 recorded days in `test/lab/data` (Uniswap v3 USDC/WETH 0.05%, March to November 2026, about two weeks apart),
  oldest first. **Not unseen data**: the strategy lab used them. Nothing here is tuned on them.
* joined into one run: each days price level is moved (whole ticks) to start where the day before ended, with dollar
  sizes and percent moves unchanged. Time between days is left out.
* every recorded trade and liquidity change replayed in a v4 pool with the real Canary contracts. Arbitrage pulls the
  pool back to the recorded price, as in the lab. Feed: that days real Chainlink answers.
* fund of $1,000,000 in full range. Config: the test config (1% start, 50x wealth cap, 0.5% clip, 2%/year longer limit
  over 30 days), pool fee 5bp in shadow mode. **Manager fees off**, so all methods are compared before fees.
* a period is 6 hours (one poke). After each, every manager takes all the money Canary allows.

## Managers (fixed, not tuned)
1. **idle**: keeps what it was given
2. **wide**: one range of about +-20%, moved only when price leaves it
3. **narrow**: one range of about +-0.6%, re-centred and rebalanced when price leaves it
4. **momentum**: all in whichever token rose last period (a bet on direction; can get lucky)
5. **MADE UP skilled**: idle, plus an invented gain added each period. It doesnt exist. Only in scenario B.
   Primary: **5bp a day** of its money. Also reported: 1bp and 20bp a day.

* **Scenario A** = managers 1-4. **Scenario B** = 1-5.

## How depositors are scored
For each period: the share of the fund a manager held x (its real return minus full range's), added up over all
managers and periods. Reported as basis points of the fund. The per manager return is the contracts own number
(behind `lagSum`). Positive = better than leaving everything in full range.

## Methods
| name | money each period |
|---|---|
| Canary | what the contracts really gave out |
| fixed 1% | 1% of the fund each (measured in its own run, sleeves held at 1%) |
| same money, split equally | Canary's total that period, equal shares |
| same money, chase | Canary's total that period, all on the best of the last day |
| equal 20% | 20% of the fund, equal shares |
| chase 20% | 20% of the fund, all on the best of the last day |

The last four use the per manager returns from the fixed 1% run. They ignore that a bigger sleeve may have to keep
more idle (stress cap) and moves the pool more.

## Pass rules
1. **A:** Canary does no worse than fixed 1% by more than 10% of fixed 1%'s size: `C >= min(F,0) - 0.1*|F|`.
2. **B:** Canary beats fixed 1%.
3. **B:** Canary beats "same money, split equally" (is the money on the right managers, not just less of it?).
4. **A and B:** Canary's loss is at most half that of "equal 20%" and "chase 20%". Expected to pass mostly because of
   size, so it **counts for little**.

**"Canary's growth adds value"** needs 1, 2 and 3. If 2 or 3 fails we dont claim it.

## What this cannot show
That a skilled manager exists (5 is invented). Anything about profit. One ordering of 20 separate days is one sample.
Managers dont react to Canary's rules or try to game them.

## Note added 2026-11-30, after a TWO day trial of the harness, before any full run
I had seen the trials output. The invented manager, as "idle plus a gain", could not grow at all: wealth moves by
`c * x`, and `c` counts only money sitting in positions, so idle money is never credited (or debited, see
`test/IdleLoss.t.sol`). That made scenario B meaningless. **Change:** the invented manager is **one full range
position** (what the passive money does) **plus the same invented gain**, re-placed each period. Edge sizes and pass
rules unchanged. Managers 1 and 4 hold no positions, so for them Canary can only ever act like a fixed 1%.
