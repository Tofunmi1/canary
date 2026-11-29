# Pass rules. Written 2026-11-30, BEFORE the 52 new days were downloaded. Change them only before any --final run,
# and say so here with the date
#
# **PAUSED, NOT IMPLEMENTED.** ./lab.py still uses its 8 day rules (README.md). To resume: fetch.py needs one day a
# week, per day protocol fee, and lab.py needs the goals and exposure limits below

## Days
60 days of the USDC/WETH 0.05% pool, one every 7 days back from block 26,500,000: `w00` (newest) .. `w59` (oldest),
each the 7,200 blocks ending at its anchor. The first 8 days used before are w00, w02 .. w14.
* TUNING (34): w30..w59, plus w08 w10 w12 w14 (strategies were already tuned on those four, so they cant be held out)
* HELD OUT (26): the rest of w00..w29
* a day that fails the replay check (CALIBRATION.md) is dropped, from either group, before any strategy runs on it

## A strategy declares its goal in its source: `goal()`
| | MARKET (default) | LOW EXPOSURE |
|---|---|---|
| must beat | holding the starting tokens, AND a full range position | the starting money kept in USDC, earning Aave's USDC supply rate of that day |
| ETH exposure | any | every 15 minutes, measured BEFORE the strategy acts: average size at most 0.05, never above 0.15 |

Exposure = how many dollars the strategy gains when ETH rises 1%, divided by 1% of the starting money.
Holding half and half is 0.50, all USDC is 0.

## PASS needs every line
1. nothing reverted, no liquidation, no unchecked venue (perp, borrowed liquidity)
2. on tuning AND on held out days, against everything it must beat (after gas and attacks):
   a. average above zero
   b. average still above zero with its single best day removed
3. on held out days it wins at least K of N days, K = the smallest number a coin would reach 5% of the time or less
   (18 of 26)
4. LOW EXPOSURE: the exposure limits hold on every day of both groups
5. no OTHER version of the strategy has looked at the held out days
