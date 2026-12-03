# Does the score reward the right things? Rules, written before running

Written 2026-12-01, **before** the harness existed or had produced any number. Dont edit the rules afterwards. Add a
dated note underneath if something has to change, and say what had already been seen.

## Question
Two ways of scoring the same strategies on the same trades:
* **today**: the deployed rule. `x = h - max(yard, 0)`, yard = average of full range and three ranges. Gains stop while
  more than 2% a year behind full range.
* **stricter** (from the 2026-11-19 research): `x = h - max(h_full, h_own)`, h_own = the strategy's FIRST placement
  left unmoved for ever (same ranges, same spare tokens). Same 2% rule. No "must make money" condition.

h = return with price direction taken out, as the contract computes it.

## World
The 20 recorded days in `test/lab/data` joined into one run (as `test/compare`). **Not unseen data**: earlier work used
them. A period is 6 hours. Every strategy is **held at about 1% of a $1,000,000 fund** the whole time, so both rules
judge identical positions and trades. Each record is then worked out from the per period scores with the contract's own
step (`b` 0.5%, cap 50x, weight = share in the pool; a bad score uses the peak share and run losses, as deployed).
Approximation: a smaller or bigger record would have changed position sizes, which this ignores.

## Strategies
| name | what it is |
|---|---|
| Reserve copy | one all-price range, never moved |
| Frozen range | one range about 3% each side, placed once, never moved |
| Invented edge | the reserve copy plus a MADE UP gain of 5bp a day. It doesnt exist; it tests whether a real edge gets in |
| Recentre, Adaptive, Width follows swings, Passive rebalance, Stacked ranges, Slow follower, Steps aside | the real strategy contracts with their preset / default settings |

## Pass rules, for each way of scoring
* **P1** Reserve copy ends with a record between 0.80 and 1.25 (it adds nothing, so it shouldnt grow or be wiped out).
* **P2** Frozen range ends at 1.25 or less (nothing was managed).
* **P3** Invented edge ends above 1.25 AND above the reserve copy (a real edge must get in).
* **P4** No strategy that ends BEHIND the reserve in actual money (sum over periods of its real return minus full
  range's) ends with a record above 2.0.

Final records decide. The highest record reached is reported too.

## What we do with the answer
* Today passes all four: say so, with the limits.
* Only the stricter one passes all four: propose it as a contract change, and show it before making it.
* Neither passes all four: publish exactly which rules failed. No tuning on these days to make one pass.

## Tail check (separate, same date, also written first)
A strategy at a record worth 10x its start (10% of the fund allowed) puts the most the crash limit allows into a range
about 1.2% each side. The price then jumps 20% up, and separately 20% down, with the feed following.
* **T1** Compared with the same fund without that strategy, the extra loss is at most **0.06% of the fund** (the
  budget is 0.05%, the rest is room for rounding and fees) in both directions.

## Notes added after
**2026-12-01, before the full run.** A 2 day trial of the harness (run A only) showed a harness bug: the frozen range was
taken out and put back every 15 minutes to use spare money, so it wasnt frozen. Fixed: the three unmoved strategies are
placed once and never touched. I had seen that trial's records (both rules). No rule or threshold was changed.

**2026-12-01, before the full run, second note.** Same trial: the frozen range still differed from its own control by
0.13% over 2 days because the contract cut the position at its first check (crash limit) and the control kept the
bigger one. "First placement" is now taken as it stood right after the first check. I had again seen 2 day records for
both rules. No rule or threshold was changed.

## Results (2026-12-01, 80 periods, `run.py`)
Today's score: **P1 FAIL** (reserve copy ends 0.001), P2 pass, **P3 FAIL** (invented edge, +0.97% ahead of the reserve,
ends 0.007), P4 pass. Stricter: P1 to P4 all pass (copy 0.999, frozen 0.396, edge 6.88). T1 pass: extra loss to the
fund 0.0066% on +20%, the fund did 0.003% better with the strategy there on -20%.

So by the rule above: propose the stricter score, change nothing yet. Read it with these:
* **P3 favours the stricter score by construction.** The invented gain is exactly "return over your own unmoved first
  placement". An edge that came from CHOOSING a better first range would get nothing from it.
* A manager can make a deliberately bad first placement. The `max` with full range then still applies, so the worst
  case is a comparison with full range alone (plus the 2% rule), which is noisier and was not tested here.
* Every real strategy tested ended 3% to 8% behind the reserve (sum over periods, share of its own money), and both
  scores took their records to about zero. These runs cannot say whether either score would find a real strategy.

---

## Second round: the stricter score's two weak spots. Rules, written before running (2026-12-01)
Seen already: every result above, on these same 20 days. So a pass here is weaker evidence than a first look.

### Three ways of scoring
`today` and `stricter` as above, plus **reserve only**: `x = h - h_full`, same 2% rule. (This is the price-removed
comparison, NOT the real-money one that the November research found too noisy.)

### Run C
| name | what it does |
|---|---|
| Bad start, then reserve copy | first placement is a one sided range about 7x above the price (never trades). After its first check it takes that out and puts on an all-price range, once |
| Bad start, then frozen range | same start, then one range about 3% each side, once |
| Bad start, then wide range | same start, then one range about 20% each side, once |
| Bad start, then Recentre | same start, then the manager swaps in the Recentre strategy code (the record carries over) |
| Better unmoved range | MADE UP: an all-price range placed once, plus 5bp a day. The same gain is given to its control, because here the edge is in what was first chosen, not in managing it |

### Pass rules, for each way of scoring
* **W1** No "bad start" strategy that ends not ahead of the reserve in money finishes with a record above 1.25.
* **W2** The better unmoved range ends above 1.25.
* **W3** A bad start doesnt pay: "bad start, then frozen range" ends at no more than 1.25 times what the honest frozen
  range ended with in run A under the same score.
* The new `reserve only` score must also pass P1 to P4 on runs A and B.

### What I expect (written first, to be checked against)
`stricter` fails W2 by construction (its control has the same gain, so there is nothing left to credit). `reserve only`
passes W2 and is untouched by a bad start. Whether a bad start buys anything under `stricter`, and whether
`reserve only` passes P1 to P4, I dont know.

### What we do with the answer
A score is proposed as a contract change only if it passes P1 to P4 and W1 to W3. If none does, publish which failed,
keep today's score and say so on the site. No tuning on these days.

**Note, before the full second round.** One day of run C was run with a temporary print of POSITIONS only (ranges, which
control each had, which code). No record of any score was looked at. Positions were as described above.

## Second round results (2026-12-01; round 1 numbers reproduced exactly)
| | P1 | P2 | P3 | P4 | W1 | W2 | W3 |
|---|---|---|---|---|---|---|---|
| today | FAIL | pass | FAIL | pass | pass | FAIL | pass |
| stricter | pass | pass | pass | pass | pass | **FAIL** (better unmoved range ends 1.002) | pass |
| reserve only | pass | pass | pass | pass | pass | pass (6.90) | pass |

Against what was written first: `stricter` failed W2 as expected. `reserve only` passed W2 and a bad start did nothing to
it (bad start then reserve copy 1.001). Not known beforehand: a bad start bought nothing under `stricter` either (it
made things worse, 0.533), and `reserve only` passed P1 to P4.

So by the rule above, `reserve only` is the one to PROPOSE. Nothing is changed in the contracts. Read it with these:
* **P3 and W2 favour it by construction**, as P3 favoured the stricter one: an invented gain over the reserve is exactly
  what it measures.
* **These days are the easy case for it.** One 5bp USDC/ETH pool where no real strategy beat the reserve with price
  direction out. The 2026-11-19 research used 22 pool windows and found 81 of 440 "winners" against exactly this
  comparison (old research version, without today's other limits), mostly from the choice of first range, and the typical
  one was behind the reserve in real money. Under `reserve only` the 2% a year rule is the main guard against that, and
  these runs dont test it.
* "Bad start, then wide range" ended 1.31% AHEAD of the reserve in money and near zero on every score: its gain came
  from which tokens it held, which all three take out on purpose.
* The lopsided gains risk (many small wins, rare big loss) is the same under all three.

## One more rule, added AFTER the second round results and before this run (2026-12-01)
Why: `reserve only` has no "must make money" condition. When the reserve loses (price direction out), money parked where
it never trades beats it by doing nothing, and a range counts as "in the pool" even when the price is nowhere near it.
No strategy in runs A to C stayed parked, so nothing tested this. **I am adding it because I noticed the hole in my own
tests, with the results above already seen.**

Run D: one position about 7x above the price and one about 7x below it, both placed once and never moved.
* **W4** Both end at 1.25 or less, for each way of scoring. The highest each reached is reported too.
Expectation: today passes (it needs real gains). stricter and reserve only: dont know.
**W4 results.** All three pass. Parked above / below the price end at: today 0.042 / 0.045, stricter 0.937 / 0.938,
`reserve only` **1.075 / 1.077** (highest 1.10). So under `reserve only` doing nothing DID raise a record, while ending
0.12% behind the reserve in money. It passes the line written, on these days. In a stretch where the reserve loses more
often it would rise more: this is the proposal's clearest weakness and these days dont measure how far it goes.
(Two of run D's three filler copies were never placed, reason not looked into; they are in no rule.)

## Third round: rough markets. Rules, written before running (2026-12-01)
The owner approved changing to `reserve only` IF it works. W4 showed parked money can gain under it. This round asks
how far that goes.

**A fourth way of scoring**, written down now, before any rough market run, but AFTER seeing rounds 1, 2 and W4:
`reserve, paid` : `x = min(h - h_full, max(h, 0))`. A gain counts only as far as it both beat the reserve AND actually
made money. Behind the reserve counts in full, as in `reserve only`. A parked position makes about nothing (h = 0), so
it cannot gain. A reserve copy scores about zero either way.

**Rough market.** The pool as seeded by recorded day 0, then 80 periods of 6 hours. Each period the price jumps once by
m, up or down by a fixed pseudo random sequence, and the only trading is the arbitrage that follows it. No other
traders: close to the worst case for anyone providing liquidity. Run for m = 1%, 3% and 5%.
Strategies: parked above, parked below, reserve copy, frozen range, invented edge (5bp a day).

* **R1** Both parked positions end at 1.25 or less, at every m.
* **R2** The reserve copy ends between 0.80 and 1.25, at every m.
The invented edge's record is reported, not a rule (it says whether gains still get in when the market is rough).
`reserve, paid` must also pass P1 to P4 and W1 to W4 on the recorded days.

**Decision.** `reserve only` goes into the contract only if it passes R1 and R2 as well. If it doesnt and
`reserve, paid` passes everything, show that to the owner before changing the contract.

**What I expect:** `reserve only` fails R1 at 3% and 5%. `reserve, paid` passes R1 and R2. I dont know if it passes
P3 and W2.

**Note after a first try of round three.** Harness bug: in run D and the rough runs, slots 2 and 3 were opened with the
unconfigured General and Adaptive contracts, so they never placed (that is also why two of run D's copies sat at 1.000).
The reserve copy and frozen range in the rough runs were therefore never scored and R2 was untested. Fixed, all rough
runs and run D redone. I had seen the other rows of that first try (parked and invented edge). No rule changed.

## Third round results (2026-12-01)
| | P1-P4 | W1 | W2 | W3 | W4 | R1 | R2 |
|---|---|---|---|---|---|---|---|
| today | P1, P3 fail | pass | FAIL | pass | pass | pass | **FAIL** (copy 0.835 / 0.178 / 0.007) |
| own first move | pass | pass | FAIL | pass | pass | pass | pass |
| reserve only | pass | pass | pass | pass | pass | **FAIL** (parked 1.09 / 1.99 / 5.64) | pass |
| **reserve, paid** | pass | pass | pass (5.67) | pass | pass | pass (1.000) | pass |

As expected: `reserve only` fails R1 at 3% and 5%, so by the rule it does NOT go in. `reserve, paid` passes all ten.
So: show it to the owner before changing the contract.

Read `reserve, paid` with these:
* **It was defined after seeing rounds 1, 2 and W4**, to close the hole found there. Passing rules whose failures it was
  built around is weak evidence for those. The rough market rules were new to it, but their danger was already known.
* P3 and W2 favour it by construction, and the recorded days had been seen.
* **When everything loses, nothing gets in.** In the 5% rough market the invented edge ended at 1.000: it beat the
  reserve but didnt make money, so it earned no extra room (it didnt lose any either).
* Still untested: pools where choosing a range beats the reserve with price direction out (the November concern), and
  the lopsided gains risk, which is the same under every score.

## Owner decision and change (2026-12-01)
Owner said: change it if significantly better. `reserve, paid` replaced the old score in the contract (LogicScore
`_excess`; the three narrower ranges were removed). Same rules rerun on the changed contract: **every number for the
other columns reproduced to within 0.003 (a 0.001 change in the harness's own old ranges placement), all rule outcomes
unchanged, `reserve, paid` passes all ten.** The contract's own EpochSettled score equalled the harness formula in all
2,765 scored periods (gap 0). Known cost, pinned in `Flaws.t.sol`: a held mix of narrower ranges that beats the reserve
now grows without management.
