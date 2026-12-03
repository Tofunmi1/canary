# Design: per-fund limits and the repeated-loss fix

**Built 2026-12-01: only the loss fix** (rules 1 to 3; "Losses" in ARCHITECTURE.md says what is and isnt covered). The
per-fund limits and the two gap fixes in section 2 are NOT built. The text below is the proposal as written. Run controls (approved code, who may call `run`) are a separate
proposal in `FRONTEND.md` and are not part of this one.

## 1. What is wrong today

A check weighs a strategy's score by `c`: how much of its allowance was in the pool **when the period opened**.
- Money lost by swapping, with nothing in the pool at the open, leaves the record untouched (temporary test: 100
  periods, record 1.00, one fund share down 0.53%).
- Positions added after the open can lose on price for free (`test/IdleLoss.t.sol`).

**Fixing the record is not enough.** A manager can close and open again with a fresh record at the starting share. The
deposit isn't taken for trading losses; it comes back after the notice period. So the money needs a limit that
belongs to the **fund** and doesn't care which strategy or slot lost it.

## 2. Three rules

Per run, the contract already knows `L`, the value lost: `max(0, before - after)`, both at the same feed price.
`A` = the strategy's allowance then (`starting share x record x fund value`). `b` = 0.5%, as today.

### Rule 1: a fund loses at most so much to runs per day (protects money)
```
used = max(0, used - dailyLimit x timePassed / 1 day) + L / fundValue
a run that would make used > dailyLimit is refused (RunLossLimit)
```
- Survives closing, reopening, topping up, frequent checks and changing strategy code.
- A run that adds no liquidity and doesn't swap is **never refused**: getting out must always work. (Removing positions
  shows no loss beyond rounding: positions are valued at the feed price, and what comes out at any other pool price is
  worth at least as much there.)
- Over `d` days the most that can be counted is `(d + 1) x dailyLimit`.

### Rule 2: losses weigh by the most that was in the pool (makes the record honest about price losses)
After every run keep `peak = max(peak, min(1, in pool / A))`. It starts each period at the share in the pool then.
**Only for a negative score**, use `max(c, peak)` instead of `c`. Gains still use `c`.

### Rule 3: money lost in runs counts in full against a bad period (covers swaps with nothing in the pool)
Keep `runShare += L / A` for the period. At a check with score `x`:
```
today = 1 + c x max(x, -b) / b
if x < 0:  factor = smaller of   1 + max(c, peak) x max(x, -b) / b      (rule 2)
                                 1 - min(runShare, b) / b               (rule 3)
else:      factor = today
record = min(fund's largest, record x factor)
```
`runShare` is a share of the allowance, not a token amount, so returning or adding money doesn't shrink it.

Two places where it could be skipped:
| Gap | Fix |
|---|---|
| A strategy not yet scored (before its first check, or after `stop`) | at that check, if it is worth less than its baseline, apply rule 3 |
| `release` most of the money mid period, then earn the small rest back | if it is below its baseline, `release` applies rule 3 first, then resets `runShare` |

**The new rules can only make a step's factor smaller or leave it the same**, never bigger than today's. So they
don't loosen the existing limit on how fast a record can grow by luck. They don't fix the scoring flaws already known.

## 3. Per-fund limits

**Revised 2026-12-01, replaces the table and bounds below where they differ.** No share is part of the design. The fund
picks **two numbers**: what a new strategy starts with, and the most one strategy can grow to
(`0 <= start <= max <= 100%`). There is **no 20% ceiling**: with big shares, fewer than five strategies fit and further
funding is refused when the fund runs out. `crashBudget` is no longer picked: it is set from `maxShare` so that
what the record allows can really go in the pool (about `10% x maxShare` covers one even range of any width;
calculated, lopsided ranges not checked). The cost: the crash limit stops being an extra brake on narrow ranges.
`dailyRunLoss` follows from the starting share (section 4) and isn't picked either.

Set when the fund is created, **fixed after that**. One storage slot.

| Setting | Meaning | Today |
|---|---|---|
| `startShare` | what a new strategy may hold | `w0` 1% |
| `maxShare` | the most a record can earn. The record is capped at `maxShare / startShare` | `w0 x mCap` = 50% |
| `crashBudget` | most one strategy's pool positions may lose in a 20% price gap | `stressShare` 0.05% |
| `dailyRunLoss` | rule 1 | new |

Checks at creation:
- `startShare = 0`: no strategies; `openSleeve` is refused.
- otherwise `0 < startShare <= maxShare <= 100%` and `5 x startShare <= 100%`; `crashBudget > 0` and
  `5 x crashBudget <= 100%`; `dailyRunLoss > 0`.
- The first fund is made in the constructor from the deploy settings. `createBook(limits)` makes the others (admin, as
  now). Event `BookCreated(book, limits)`.

**The five slots are shared by all funds** (`MAX_LIVE` is global), not five each. One fund's strategies can fill them
all. I haven't proposed changing that. `FRONTEND.md` assumed five per fund; with one fund it is the same.

Crash budget needed for **all** of a starting share to fit in a range about 1.2% each side: about 0.093% at 1%, 0.28% at
3%, 0.37% at 4%, 0.93% at 10% (formula; 0.29%, 0.39% and 0.97% were tested and fitted). Wider ranges need less.

## 4. How big should the daily limit be?

Measured 2026-12-01: three recorded days (Sep 16, Aug 19, Oct 14) replayed through the current contracts with
Adaptive, Recentre and Passive rebalance, each starting at 1%, test settings, successful runs only. Temporary test,
removed.

| | Sep 16 | Aug 19 | Oct 14 |
|---|---|---|---|
| Lost in runs, all three, whole day, share of the fund | about 0.0001% | about 0.0009% | about 0.0004% |
| Worst hour | about 0.0001% | about 0.0002% | about 0.0004% |

The worst single run lost 0.099% of its strategy's allowance (Recentre, Aug 19).

Choices, for a fund with a 1% starting share:

| `dailyRunLoss` | Room above the worst recorded day | Most counted in a year if abused every day |
|---|---|---|
| **0.005% (suggested)** | about 5x | about 1.8% |
| 0.01% | about 11x | about 3.7% |
| 0.002% | about 2x | about 0.7% |

Costs and the limit both grow with the starting share and with how many strategies trade, so the suggestion is
**0.005% per 1% of starting share**: at 4%, 0.02% a day, which allows about 7.3% a year of sustained abuse. A daily
limit slows abuse; it doesn't end it. Removing the code from the approved list, or depositors leaving, ends it.

Three calm-to-ordinary days with three strategies is thin evidence. A wild day could hit the limit; the effect is that
swapping runs are refused until it refills, while getting out still works.

For scale: the repeated-loss test lost about 0.0054% of the fund (net) in an **average** period, already more than
0.005%. Calculated, not tested: over its 17 simulated hours the limit would let at most about 0.009% be counted, against
0.53% lost today.

## 5. What the record rules would have changed

Same three days. Final record under the new rules as a share of today's, over 23 scored checks each. **Approximate:**
recalculated from the same scores, ignoring that a smaller record would also have meant smaller positions afterwards.

| | Sep 16 | Aug 19 | Oct 14 |
|---|---|---|---|
| Adaptive | 96% | 98% | 95% |
| Recentre | 99% (98.9% with rule 3) | **16%** | 94% |
| Passive rebalance | 100% | 99% | 98% |

- **Rule 2 does almost all of it**: 1 to 5 of 23 checks harsher per strategy per day.
- **Rule 3 changed one check** in all nine strategy-days. It barely touches these strategies.
- **Recentre on Aug 19 is the cost to weigh:** its record would have ended at about a sixth of today's. Under rule 2 that
  is loss on money that really was in the pool but didn't count. It is also severe.

Gentler option for rule 2: weigh by the **average** share in the pool over time instead of the peak. It is fairer to a
short exposure, but needs more storage and updates, and money that is in only while the price moves counts for little.
I suggest the peak: simpler, and it can't be timed around.

Already true today, and rules 2 and 3 make it happen more often: a score of -0.5% or worse at full weight takes the
record to **0 for good**. That strategy can then hold nothing. The manager can close it and open a new one, which starts
at the starting share, never higher.

## 6. What this does NOT stop

1. **A late price feed.** `L` is measured against the feed. A trade at a price the feed hasn't caught up with can lose
   more than `L` shows, and with a low pool fee the gap could be several times the counted cost. Nothing here limits
   that. Possible addition: also count a fixed fraction of every swap's size toward rule 1, or cap daily swap volume.
   Neither is measured, so neither is in this design. **Needs a measurement before real money.**
2. **Using up the limit to block others.** One strategy can spend the whole fund's daily limit; the others can then only
   get out until it refills. Approved code makes this harder, not impossible (a manager's settings can still churn).
3. **Price losses.** Still bounded only by size and the crash budget.
4. **Vault losses.** They have their own charge; unchanged and outside rule 1.
5. **Skill.** A good record still doesn't show it.

## 7. Contract changes, if approved

| File | Change |
|---|---|
| `lib/Types.sol` | `Limits` struct; `Sleeve` gets `peak`, `runShare` (one slot); one slot per fund for `used` + time |
| `CanaryBase` | limits per fund replace the `W0`, `M_CAP`, `STRESS_SHARE` fixed values (six places use them) |
| `LogicBooks` | `createBook(limits)`, checks, event |
| `LogicSleeves` | end of run: rule 1, update `peak` and `runShare`; note whether the run added liquidity or swapped; `release` gap |
| `LogicScore` | rules 2 and 3, fund's record cap |
| `LogicOutside` | its two uses of the starting share and record cap |

**Risks:** `LogicScore` has 1,585 bytes spare and `LogicSleeves` 2,596. It may not fit; code would then move to
`LogicOutside` or `LogicBooks`. Runs and checks will cost more gas (more storage); not measured yet. Existing tests that
set `w0` need updating.

## 8. Tests it must pass
- The repeated trade-back-and-forth loop: fund loss stays within rule 1.
- The same with close and reopen each period, and with several slots.
- `release` before a check, and losses before the first check, don't escape rule 3.
- `IdleLoss.t.sol` flips: the later loss now lowers the record.
- With the limit used up, removing positions, `deleverage`, `close`, deposit and withdraw all still work.
- For any sequence, each factor is never above today's (random test).
- Two funds with different limits each follow their own; bad limits are refused.
- Replay the three days with the real implementation: no honest run refused; record changes compared with section 5.
- Full offline suite, contract sizes, gas for `run` and `poke`.
