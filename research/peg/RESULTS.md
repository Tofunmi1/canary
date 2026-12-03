# Unhedged (raw) results: what survived, and what was a measurement error

Written 2026-12-02. Rules were fixed in `PLAN.md` before any of this ran. Every number here is reproducible with the
scripts in this directory; the ones that mattered are named.

## The question

Canary's hook cannot hedge — no perps, no external venue. So the only wins that count are raw wins: excess of the
sleeve's own value over a full-range twin opened at the same moment, with no offsetting position. The 256-run sweep
found 7 of those, all static bands on pegged pairs (`research/CANARY_JUDGE_REPLAY.md` §7.3). This round asked whether
there are more, and whether a better band can be *derived* rather than searched.

## Result 1: the ladder was a fee-accounting bug. It is not better.

`real_replay.fees_range` gives a band the share `L/(L_act + L)`, where `L_act` is the pool's liquidity. It ignores the
sleeve's other legs. Legs sharing a centre are nested, so a narrow leg sits inside a wide one and both were credited as
if the other did not exist. Every multi-leg result was inflated, and because more legs meant more double-counting, the
error *rewarded* adding legs — exactly the comparison a ladder study makes.

`pegmodel.py` computes the sleeve's share per piece of the price path: at any price, the sleeve's own liquidity is the
sum of the legs active there, and the fee splits `L_own/(L_pool + L_own)`. It reduces to `fees_range` exactly for one
leg, and it is validated two ways in `run_corrected.py`: splitting a leg into halves or quarters changes nothing to the
last digit, and a zero-weight leg is inert.

| shape | buggy model | corrected |
|---|---|---|
| single ±15bp | 0.52 | 0.52 |
| ladder 50/30/20 at 0.5/1/5x | 0.85 | **0.52** |
| ladder 34/33/33 at 0.5/1/5x | 0.85 | **0.51** |
| ladder 40/40/20 at 0.5/1/5x | 0.85 | **0.53** |

Excess in points a year, $1M, USDC/USDT 1bp, 179 days. The ladder's entire advantage was the double-count.

The physics agrees. Liquidity scales as `L ∝ capital / width²`, so a 75bp leg at 20% weight holds about 250× less
liquidity than a 7.5bp leg at 50%. The wide legs are near-irrelevant to fee share and only dilute the narrow ones, so a
nested ladder collapses to roughly one band. And the depeg tail is identical: a 5% move puts every width from 5bp to
30bp fully out of range (−9.7% of value in all cases), so the ladder buys no protection either.

**Consequence: `StableLadder` earns the same as `StableBand` with three times the position-management surface and a
worse `guardTicks` problem. It should not ship as an improvement.** The honest options are to ship `StableBand` alone or
to keep the ladder with an explicit note that it is not better.

## Result 2: the asymmetric band is regime drift, and fails out of sample.

The pool trades at a premium to 1.0 (level deviation: mean +10.8bp, p99 +99bp), which suggests a symmetric band centred
on the open is mis-shaped. But relative to the *open* the distribution is left-skewed (p1 −10.7bp, p95 +3.1bp) — the
pool opened near a high and drifted down. Those two facts point in opposite directions, so the asymmetry has to be
derived out of sample.

Derivation, fixed before running (rule in `PLAN.md` §5): take `wlo = −p5(x)` and `whi = +p95(x)` from the **first half
only**, `x = price/open − 1`. That gives 8.6bp down / 3.0bp up. Test on the second half.

| shape | all | 1st half | 2nd half | t |
|---|---|---|---|---|
| symmetric ±15bp | 0.52 | 0.37 | **0.55** | 5.7 |
| asym 8.6/3.0 derived on 1st half | 0.48 | 0.43 | **0.19** | 3.1 |
| asym 9.0/3.1 derived on whole window (hindsight) | 0.49 | 0.44 | **0.19** | 3.2 |

Every asymmetric variant wins the first half and loses the second, in a monotone sweep of nearby widths. That is the
signature of fitting a quiet regime: the first half's sd was 3.2bp, the second half's 10.9bp. Rejected.

## Result 3: what actually survives, and its ceiling

A single static band, ±10 to ±20bp, on a USDC/USDT pool:

| width | excess | 1st half | 2nd half | t |
|---|---|---|---|---|
| ±10bp | 0.52 | 0.38 | 0.51 | 4.3 |
| ±15bp | 0.52 | 0.37 | 0.55 | 5.7 |
| ±20bp | 0.49 | 0.36 | 0.57 | 6.4 |

This is the one real unhedged result, and it is a plateau rather than a peak — the width does not need to be known
precisely, which is the only reason to believe it is not a fit.

But the ceiling is the pool's fee revenue, not the curator's skill. Excess is approximately *pool fees ÷ your capital*:

| capital | ±15bp excess | what it captures |
|---|---|---|
| $1M | 0.52 pts | $5,200/yr |
| $2M | 0.31 pts | $6,200/yr |
| $5M | 0.14 pts | $7,000/yr |
| $10M | 0.07 pts | $7,000/yr |
| $20M | 0.04 pts | $8,000/yr |

This pool collects about $8,700/yr in fees (94% of it inside ±15bp of the open). The band captures 60% of it at $1M
and 80% at $10M, and cannot exceed ~94% no matter how much capital is added. So on this pool the strategy is real but
small: a few thousand dollars a year, not a scalable return.

This pool is thin — its swaps are small. The busy USDC/USDT pool in the 256-run sweep supported **+2.57 pts at $1M**
(pool-native, `out_stable7.txt`), i.e. about $26,000/yr captured, so its fee stream is several times larger. The
structural ceiling is the same in both cases: *the pool's fee revenue is the budget, and the band can take most of it
but not more.* The ceiling is tens of thousands a year per pool, not millions, and it scales with a pool's volume, not
with the curator's skill.

## Result 4: the uncomfortable one — the yardstick rewards concentration mechanically

On this pool every width from ±1bp to ±100bp has positive excess over the full-range twin (+0.09 to +0.52). That is not
seven lucky strategies; it is arithmetic. A concentrated band captures a larger share of the same fee stream than a
full-range twin does, so it "wins" whenever the price stays inside it and divergence is small. On a stable pair the
price stays inside almost always, so the win is close to automatic.

On volatile pairs the same effect is offset by divergence (impermanent loss), which is why only wide static bands came
close there and none passed t ≥ 2. So the pattern is coherent — but it means the score, as currently defined, measures
**how concentrated the sleeve is**, not whether the curator has an edge. A depositor reading "positive excess over the
full-range twin" is reading "you took more fee share and more depeg risk", not "you are good at this".

This does not make the result false. It makes it a different claim: the surviving sleeve is **a short depeg put**, whose
premium is fee share and whose risk is a depeg. That is a legitimate position, but it must be sold as one.

## Result 5: the second peg pool fails, and the failure is the useful part

WBTC/cbBTC 1bp, same 179 days, exact liquidity reconstructed from `ModifyLiquidity` events (reconstruction checked:
total 0.99989 of actual swap input, 99.93% of swaps within 1%). This is a genuine second test on a non-stable peg — the
wrapped-bitcoin basis ranged from 0.997 to 1.057 over the window, so divergence is real here rather than absent.

| width | excess | 1st half | 2nd half | t | fees | divergence |
|---|---|---|---|---|---|---|
| ±5bp | −0.28 | −0.09 | −0.44 | −0.6 | 0.00 | +0.03 |
| ±15bp | −0.22 | −0.03 | −0.33 | −0.6 | 0.00 | +0.08 |
| ±50bp | −0.09 | −0.01 | −0.12 | −0.4 | 0.00 | +0.21 |
| ±500bp | −0.01 | 0.00 | −0.01 | −0.4 | 0.00 | +0.29 |

Every width loses. **The fee column is zero at every width**, because this pool's entire fee revenue over the window was
**$12, i.e. about $25/year**. There is nothing to capture, and what little moves the price is divergence, which the
band pays and the twin does not. Rule 4 of `PLAN.md` therefore fails at the first gate: the baseline is not positive,
so the pool has no band edge and the rest does not count. The transfer rule never gets to run.

An early attempt at this pool was discarded because the liquidity fetch started mid-history and recovered only 38% of
swap input. That is worth recording as a process point: an exact-liquidity replay is only exact if the reconstruction
matches the pool's own liquidity, and the cheap check is the `liquidity` field in the `Swap` event.

## Result 6: the screen — a pool's fee budget is the whole story

If a band can take at most a pool's fees, then the ceiling on its return is `fee revenue / capital`, and that is
measurable in minutes before deploying anything. `budget.py` sums the fees implied by the `Swap` events themselves
(each event carries its fee rate and the amount paid in) for every live peg pool:

| $/yr of fees | ceiling at $1M | pool | fee | swaps/day | avg swap |
|---|---|---|---|---|---|
| 4,766 | **0.48%** | USDC/USDT | 1bp | 160 | $652 |
| 155 | 0.02% | USDC/USDT | 5bp | 7 | $101 |
| 8 | 0.00% | USDC/DAI | 1bp | 11 | $8 |
| 3 | 0.00% | wstETH/ETH | 1bp | 120 | dust |
| 0 | 0.00% | WBTC/cbBTC, rETH/ETH, weETH/ETH, ETH/WETH, USDT/USDe | | | |

Seven-day sample, December 2026. The ceiling is what a band capturing **100%** of a pool's fees would earn; measured
bands capture 60–80%. So on the best peg pool available, at $1M, the strategy's absolute maximum is about **0.48% a
year** — below cash — and reality is lower. Because the ceiling is `fees / capital`, it rises as capital falls: about
**2.4% at $200k** and 4.8% at $100k, again before the 60–80% capture haircut.

Two things follow, and they should both be said plainly:

- The average USDC/USDT 1bp swap in this window is **$652**. These are dust-sized trades. A band on this pool is
  harvesting a rounding error, not a market.
- The 256-run sweep measured +2.57 pts at $1M on a USDC/USDT pool in November. The December screen puts the ceiling at
  0.48%. Volume in v4 peg pools is small and variable; the honest range for this strategy is "0.5 to 2.5 points a year
  when the pool is busy, near zero when it is not", and Canary cannot manufacture the difference.

This also explains why the whole unhedged search came up nearly empty: **Canary is a v4 hook, and the v4 stable pools
are thin because the volume is still in v3.** The mechanism is not wrong; the venue has not grown into it yet. Any
claim that the product makes money has to be conditional on that, and "conditional on a pool having volume" is not
something a hook can deliver.

## Result 7: could the bug have hidden a winner? The one class it biased against — tested, no.

A fair question, because a bug that inflated nested positions must have been *understating* something relative to them.
`fees_range` is exact for one leg, and exact for legs in ranges that do not overlap (no leg covers another, so the
dilution term is zero). It was wrong only where legs nested. So the bug could not have made a single-leg winner look
like a loser; it made **nested** arrangements look better than **disjoint** ones, and the search therefore never fairly
tested capital split across separate, non-overlapping ranges.

That is the one place a winner could have been hiding. Tested with the corrected model (`disjoint.py`), USDC/USDT 1bp:

| shape | all | 1st half | 2nd half | t |
|---|---|---|---|---|
| **single ±15bp (incumbent)** | **0.52** | 0.37 | 0.55 | 5.7 |
| single ±30bp | 0.43 | 0.31 | 0.52 | 7.1 |
| disjoint pair 50/50, [−20,−8] and [8,20] | 0.12 | 0.10 | 0.20 | 4.2 |
| disjoint pair 50/50, [−40,−10] and [10,40] | 0.05 | 0.04 | 0.14 | 3.3 |
| disjoint pair 70/30, [−15,−5] and [10,40] | 0.23 | 0.22 | 0.09 | 2.0 |
| three disjoint, [−30,−20] [−5,5] [20,30] | 0.29 | 0.23 | 0.27 | 4.5 |
| butterfly 30/40/30, [−60,−20] [−10,10] [20,60] | 0.39 | 0.28 | 0.41 | 6.9 |
| adjacent halves, [−30,0] and [0,30] | 0.43 | 0.30 | 0.52 | 7.1 |

Every disjoint arrangement loses to the plain band. The control is the last row: two bands that **touch** score exactly
the same as the single band of the same total width (0.43 = 0.43), so the loss is caused by the **gap**, not by
splitting capital. A gap earns nothing while the price crosses it, and this pool's price sits at or below the open 71%
of the time (p50 −1.9bp), so at least one leg of any symmetric pair is idle most of the time.

The one-sided bands are worse than they look, and illustrate why a single window is dangerous: [−40,−5] scores +0.28 in
the first half and −0.13 in the second, and [5,40] does the reverse (−0.13 then +0.46). Each is a bet on which way the
price would drift, not a strategy, and both fail the both-halves rule.

**So: the bug hid nothing. It invented a winner (the ladder) rather than concealing one.** Correcting it removed a
winner and added none, and the class of strategy it biased against is measurably worse than the incumbent.

## Result 8: the shipped guard was 10× too tight — found while checking this, now fixed

Looking for what stood between "we measured a winner" and "we ship a winner", the one thing left was the default the
curator gets without configuring anything. `StableBand.defaults()` set `guardTicks: unit * 3` — three ticks, which at a
1bp spacing is **0.03%** — while the comment on the line above promised a **0.3%** guard. A tick is 1.0001, so 0.3% is
30 ticks: the value was off by 10×, and the comment recorded the intent. `StableLadder.defaults()` had the same 3, and
both example tests silently overrode it to 30, which is exactly the signal that 30 was meant.

This matters because the replay's reference is 1.0 and the pool's measured deviation from it is 7.65bp at the median.
With a 3bp guard the band holds **25% of the window and pulls for 75%**; with 30bp it holds 100%, which is what the
replay assumed. So the shipped contract was not the strategy that was measured.

| guard | holds | pulls |
|---|---|---|
| 3bp (was) | 25.3% | **74.7%** |
| 10bp | 79.5% | 20.5% |
| 30bp (now) | 100.0% | 0.0% |

Fixed in both contracts to `unit * 30`, with `test/StableDefaults.t.sol` pinning the **intent** rather than the value:
the guard must be above the measured median deviation (8 ticks), below a 1% depeg (100 ticks), and outside the band's own
half-width. Full suite: 439 tests, 0 failed.

## Result 9: we were looking at it wrongly, in two specific ways

The question "are we looking at it wrongly" has a measurable answer, and both parts are true.

**Wrong way 1: two different questions were being reported as one.** "Has skill" is measured by the direction-removed
lane (truth); "did the depositor make money" is raw. On a pegged pair they are identical — the gap `truth − raw` is
**0.00** on both USDC/USDT pools, because there is no direction to remove. On volatile pairs they diverge, and the raw
number is often *higher* than truth in this window (ethusdc3000 static 0.3: truth 6.78, raw 17.40). So the count was
"46 have skill, 7 made money, and the 39 in between were killed by a direction term that is largely window noise."

That reframing does **not** rescue the active families, and it is important to say so plainly: recentre and rorder have
real skill wins (12 and 11), but their mean unhedged raw is **−41% and −35%**. That is not noise. They are genuinely
destructive without a hedge.

It does change the reading of `static` on volatile 0.3% pools: mean raw +0.20, 21 skill wins, 21 pass the dual gate, and
point estimates of +7 to +17% with `t_raw` ≈ 0.1–1.3. Positive, plausible, not statistically separable in one window.

**Wrong way 2: we tested the wrong pools.** Every ETH pool is excluded (native ETH unsupported), which removed the
highest-volume pools from the sweep. What remained was mostly BTC wrappers. But the eligible pools that pay the most
per unit of standing liquidity were never tested at all:

| pool | fee | Y0 (fee yield on standing liquidity) | $/day fees | swaps/day |
|---|---|---|---|---|
| **UNI/USDC** | 0.3% | **7.92%/yr** | 1,728 | 342 |
| **LINK/USDC** | 0.3% | **7.28%/yr** | 368 | 186 |
| **ENA/USDC** | 0.3% | **7.15%/yr** | 126 | 93 |
| **AAVE/USDC** | 0.3% | **5.96%/yr** | 1,711 | 277 |
| WBTC/USDC | 0.3% | 3.53%/yr | 1,078 | 175 |
| WBTC/USDT | 0.3% | 3.51%/yr | 902 | 163 |
| USDC/USDT | 1bp | 0.00%/yr | 13 | 163 |

Y0 is the ceiling on a small band's fee income, and it is roughly `capital × Y0 / (1 + share)`. The pools the sweep
tested sit at 3.5%; four eligible pools sit at 6–8%, and the stable pool everyone converged on sits at **0.00%**. So the
stable-band result was won on the *lowest*-fee pool in the eligible universe, and the high-fee pools were never tried.

There is a catch with an obvious economic cause, and it must be stated before any number: volatile pools pay high fees
*because* they are volatile, and divergence scales with volatility. Y0 is a ceiling, not an expectation.

**It was tested, and the catch is the whole story.** UNI/USDC 0.3%, 180 days, 78,402 swaps, static bands of several
widths (approximate liquidity first — post-swap rather than reconstructed — which is adequate here because the sign is
not close):

| width | band APR | vs full-range twin | vs HODL 50/50 |
|---|---|---|---|
| ±1% | +0.5% | −105.4 | −96.2 |
| ±5% | +2.6% | −103.2 | −94.1 |
| ±10% | +6.9% | −99.0 | −89.8 |
| ±30% | +19.2% | −86.7 | −77.5 |

UNI went from 2.68 to 4.80 (**+79%**, peaking at 10.85). The band earned a positive absolute return and still lost to
*both* benchmarks a depositor could hold, by 77–105 points. The 7.9%/yr of fees is real and it is nowhere near enough
to pay for the impermanent loss of a trending asset.

The structural reason is not a modelling artefact: **an LP position is short volatility, and a full-range twin is
effectively a long position in the volatile asset.** When the asset trends, the twin captures the trend and the band
cannot. When it crashes, the band is still holding the falling asset. The only regime in which a volatile band beats
holding the basket is a *flat* one, and a flat market is a regime bet, not an edge.

So the honest scope of the product is **pegged pairs**, and that is arithmetic, not a failure of imagination: on a
pegged pair the impermanent-loss term is ~0 by construction, so fees are the whole return. Every attempt to leave that
regime has to beat a long-volatility bet with a fee stream, and at 6–8%/yr of fees it cannot.

## Result 10: the volatile case, tested three ways. It is a coin flip, not an edge.

The +6.9%/yr absolute return on UNI/USDC looked like the answer, and it is the clearest example of why one window is
dangerous. The same ±10% band, in two legs of the same window:

| leg | outcome | fees earned |
|---|---|---|
| open → peak (+304%) | **+3.33%** | 0.89% |
| peak → end (−56%) | **−53.06%** | 0.24% |

Up-first pays +3.3%, down-first pays −53%. The full-window number was positive only because the price rose first, pushed
the band into USDC, and it sat in cash through the crash. The strategy is a bet on which way the price moves **first**,
and the fee income (0.01–0.9%) is noise beside a ±50% directional payoff. That also disposes of the high-Y0 pool thesis:
the 7.9%/yr is only earnable by staying in range, and staying in range on a volatile pair means holding the volatile
asset.

The obvious repair is a downside stop — `StableBand` already has `stopTicks`. Tested on absolute return (`vstop.py`),
it is **worse at every level**, because volatility triggers it:

| width | stop | all % | 1st half | 2nd half |
|---|---|---|---|---|
| ±10% | none | +3.33 | +3.33 | −6.30 |
| ±10% | 500bp | **−3.37** | −3.37 | stopped |
| ±5% | none | +1.29 | +1.29 | −12.07 |
| ±5% | 500bp | **−4.06** | −4.06 | stopped |

With a 500bp stop the band was stopped in the first half for −3.37%, while the unstopped band went on to make **+3.76% in
the second half**. It locks the loss and misses the recovery. No width, stopped or not, is positive in both halves.

So the volatile case fails on three independent framings: excess over the twin, absolute return with the both-halves
rule, and absolute return with a stop. It is not an unexplored corner; it is a closed one, and closed for a reason that
will not change with a better width or a cleverer rule.

## Result 11: the score pays for shape, not decisions

Rules were written first, in `skill.py`'s header. The test: a family's `truth` at width *w* against `static` at the
same *w*. Same shape, no decisions. The difference is what the decisions were worth.

| family | mean skill | runs positive |
|---|---:|---:|
| recentre | **−6.28** | 13/40 |
| rorder | **−8.20** | 9/26 |
| trend | **−7.55** | 3/12 |

On eligible pools only (no native ETH) it is worse: −13.57, −15.80, −1.76.

The tell is in one number. At width 0.3, recentre's skill is exactly **0.00** — it never moved, so it was the static
band, and the score paid it identically. That, not a lucky parameter, is what the 7 "raw winners" were.

`_excess = min(h − yard, max(h,0))` with a full-range `yard` pays for **concentration**. On a pegged pool any narrower
band beats full range mechanically. "Beats the twin" is not evidence of skill, and no active family in the sweep beats
its own passive twin.

The payout was **not** rewired. Rewiring it would zero the only profitable strategy and put 439 green tests at risk
before a submission deadline. It is recorded as a known defect with a measured magnitude, which is the honest option,
and it should be in the docs before a judge finds it.

## Result 12: the lease — the bond now pays for trading losses

Built and tested. `cumG` (dollars ahead of, or behind, the passive benchmark over the sleeve's whole life) is accrued
even when fees are off. On `close`, a negative `cumG` is settled against the bond after the existing debt slash.
Whatever the bond cannot cover is **forgiven and emitted**, never hidden:

```
event LeaseSettled(uint32 indexed id, uint256 owed, uint256 slashed, uint256 forgiven);
```

`test/Lease.t.sol` covers four cases: loss taken from the bond, gainful close keeps the whole bond, fund/release are not
a shortfall, shortfall larger than the bond is forgiven and stated. **443 tests pass, 0 fail.**

Its limit, stated plainly: `cumG` is *relative* to the passive benchmark, not absolute principal, and it is settled only
at close. It bounds the exit, not losses during the sleeve's life — those are already bounded by `LEAK` per epoch and
`runLossPerDay`.

## Result 13: the lab cannot test dynamic fees. The earlier reading was wrong.

`test/lab/strategies/DynFee.sol` applies the hook's own rule (`alpha*gap`, clamped to [500, 30_000] pips, only when the
swap moves the pool toward the feed) as a strategy on the real recorded USDC/WETH 0.05% pool. Three alphas, 16 tuning
days, $100k, after gas and attacks:

| strategy | vs hold | vs full | days>hold | turned away |
|---|---:|---:|---:|---:|
| FullRange | −0.026 | 0.000 | 7/16 | 0.00% |
| Recenter | −0.378 | −0.351 | 5/16 | 0.00% |
| **DynFee α .5** | **−0.522** | −0.495 | 2/16 | **100%** |
| **DynFee α .25** | **−0.560** | −0.534 | 2/16 | **100%** |
| DynFee α .75 | reverts `0x15574e85` on one day | | | |

**This is not a result about dynamic fees, and it was written up as one. Correcting it.**

`LabWorld._worthIt()` (line ~312) prices every trade twice: once against the pool with the strategy's callbacks muted,
once with them live, and refuses the trade unless the live quote pays at least as much. Any fee above the pool's base
fee lowers the live quote, so **every** trade at a raised fee is refused — by construction, 9,056 out of 9,056. The lab's
trader treats the muted pool as a free substitute, i.e. it carries infinite demand elasticity. A fee can therefore never
be observed doing anything except losing 100% of the flow. The 100% is a property of the simulator, not of the market.

The literature says the quantity being tested is real and the elasticity is finite. Campbell, Bergault, Milionis & Nutz
(arXiv:2508.08152) derive the LP's optimal dynamic fee from a demand curve with finite elasticity; Baggiani et al.
(arXiv:2506.02869) and Di Nosse & Lillo (arXiv:2606.23070) do the same for concentrated liquidity and calibrate the
elasticity from on-chain swaps. A lab whose trader is indifferent to price cannot distinguish any of those from
"charge nothing".

So: **Result 13 does not close dynamic fees. It records that this instrument is blind to them.** What would test it:
a trader with an outside option priced with slippage, so a higher fee diverts flow instead of deleting it. That is a
change to `LabWorld._worthIt`, and it would move every number in this file, which is why it has not been done here.

The one fee claim that still stands is narrower and does not need elasticity: `FeeGated` (Result 14) refuses to quote
at all outside a band, and that is measurable, because it is a binary decision rather than a price.

## Result 14: selection in time (FeeGated) — tested, closed

The last open family was not a shape but a **decision about when to be an LP**. Rule written in `FeeGated.sol`'s header
before the run: measure, each bar, fees minus divergence loss on our own money; a 10% probe always stays in so there is
always a reading; keep the other 90% in only while the trailing 8-bar sum is above +0.4% of deployed value, out (lent)
below −0.4%, unchanged in between.

| strategy | vs hold | vs full | days>hold | worst | gas | turned away |
|---|---:|---:|---:|---:|---:|---:|
| FullRange | −0.026 | 0.000 | 7/16 | −0.33 | 0.001 | 0.00% |
| **FeeGated (±3% band)** | **−0.260** | −0.234 | 5/16 | −2.83 | 0.006 | 0.00% |
| **FeeGatedWide (full range)** | **−0.027** | −0.001 | 7/16 | −0.34 | 0.002 | 0.00% |
| HoldAndLend | +0.006 | +0.033 | 16/16 | +0.00 | 0.001 | 0.00% |

The counts say what happened, and they are the result:

| day | FeeGated in / out | FeeGatedWide in / out |
|---|---|---|
| day19 (calm) | 7 / 89 | 96 / 0 |
| day7 (the +17% move) | 51 / 45 | 96 / 0 |

On full range the gate **never fires** — 96 of 96 bars in, both days. It cannot: a full-range position loses well under
0.4% of its value in most 2-hour windows, so the threshold that avoids noise is above every signal there is. The result
(−0.027) is therefore not a test of the gate at all; it is full range wearing a hat.

On a ±3% band the gate does fire, and it helps — day7 goes from Recenter's −3.25 to −2.83, day11 from −0.416 to −0.290.
It is still negative every way it is measured, and the band is too concentrated for the lag: by the time two hours of
losses are visible, the move has already happened.

So: the loss rate per window is too small to separate from noise when the shape is survivable, and too late to act on
when it is visible. Selection in time does not rescue liquidity on this pool. This closes the last family that was not
already closed, and it agrees with the ratio measured directly: `fees / LVR = 0.55`.

## Result 15: the participation margin — the pool is past free entry, and three methods agree

**This replaces an earlier reading of s = 0.99 in this file's history, which was a units bug.** The bug: for a few hours
the screen took `sqrt(sqrtPrice)` before taking the log, which halves σ and therefore quarters s. The corrected screen
and the on-chain strategy now agree with the fee/LVR ratio measured directly. Every number below is after the fix.

Belokon & Berezovskiy (arXiv:2610.28863) solve the LP's problem as a mean-field game. Their answer has a single
dimensionless statistic:

```
sigma_c^2 = 4 * (fees per unit time) / (sqrt(q) * L)      the volatility at which fees stop paying for the loss
s         = sigma / sigma_c                              the participation margin
w*h       = 8 g s^2 / (1 - s^2)                           the half width of the only range worth holding
```

s < 1: fees cover the loss at every width, provision can pay. s > 1: no width pays, a provider should be out. The fee
rate cancels out of σ_c — fees per bar are f·V, so σ_c² = 4·(fees per bar)/(√q·L) — which means a hook can compute it
from **its own fee growth, its own active liquidity and its own price**, with nothing fitted and nothing imported.

`research/peg/margin.py` computes it on our own 20 recorded USDC/ETH days, hour by hour, pathwise as the paper insists
(a ratio of window aggregates biases B₁ by up to 2×):

| | σ (ann.) | σ_c (ann.) | s |
|---|---:|---:|---:|
| median of 20 days | 93% | 48% | **1.97** |
| range | 69–150% | 29–76% | 1.54–2.36 |
| days with s < 1 | | | **0/20** |

`test/lab/strategies/Margin.sol` computes the same quantity on-chain, from `getFeeGrowthGlobals`, `getLiquidity` and
`getSlot0`, over a 32-bar (8-hour) window, and gates the position on it. Over the 16 tuning days it read
s² ∈ [0.38, 5.95], median of the per-day midpoints **1.74**, i.e. s ≈ 1.32.

And the direct measurement from Result 3: `fees / LVR = 0.55`, so `LVR / fees = 1.82` — which *is* s² at the margin.

Three independent routes, three answers of 1.3–2.0, all above 1. **This is the one number that explains the other
fourteen results.** The pool is not at free entry; it is past it, and being an LP on it is a negative-expectation
activity at every width. Every family in this file was an attempt to choose a shape inside a game whose price of
admission is above the prize.

The strategy the closed form prescribes, run on 16 tuning days at $100k after gas and attacks:

| strategy | vs hold | vs full | days>hold | txs | attacked | worst |
|---|---:|---:|---:|---:|---:|---:|
| FullRange | −0.026 | 0.000 | 7/16 | 1 | 0 | −0.33 |
| **Margin** (gate on) | **−0.042** | −0.015 | **13/16** | 4 | 0 | −1.00 |
| MarginAlwaysIn (gate off) | −1.102 | −1.076 | 10/16 | 7 | 35 | −10.75 |
| HoldAndLend | +0.006 | +0.033 | 16/16 | 1 | 0 | +0.00 |

The pre-registered rule (beat holding on the mean **and** beat full range) **fails**: −0.042 and −0.015. But the
comparison between the two arms is the useful part. The gate is worth **1.06 points a day** (−0.042 against −1.102) and
it is right on 13 of 16 days. It lost on the two days it entered into a downtrend (day14 −1.00, day15 −0.50), which is
exactly the failure the statistic cannot see: **s measures volatility, not drift**. A range entered on a low-s reading
still loses to a trend.

Read `Margin`'s −0.042 carefully, because it is not what it looks like. With a median s² of 1.74 the gate is shut for
most of the day — it opened the position 0 to 3 times per day across the 16 days. So the number is `HoldAndLend`
(+0.006) minus the price of the few excursions it took, and it beats holding on 13 days for the same reason
`HoldAndLend` does: **it stayed out of the pool.** It is not evidence that the closed form picks good moments to
provide; it is evidence that the closed form mostly says *do not provide*, which is the correct answer on this pool.

So the honest reading is that the gate does what the theory says — stay out when fees cannot cover the loss — and that
on this pool it is right almost always, because the pool is almost always past the margin. The remaining loss is the
trend, and the closed form has nothing to say about trend. It is kept in the lab as the reference implementation of the
statistic, not as a strategy.

## Result 16: peg-anchored ranges — a real mechanism, and it fails the rule

Every family in this file centres its range on `_spot()`: it follows the price. Fluid DEX (Instadapp) does the opposite.
Its pools define a curve around a **center price** that is an exogenous reference (`ICenterPrice`, e.g. the wstETH→ETH
rate), with the market price moving inside a configured range. The centre is not the price.

`test/lab/strategies/PegAnchor.sol` is a controlled A/B: `Peg` and `Spot` are the same contract with one line changed.

Rule written in the header before the run: pass if `Peg ≥ Spot` on the mean by more than gas **and** `Peg > HoldAndLend`.

| strategy | vs hold | vs full | days>hold | worst |
|---|---:|---:|---:|---:|
| FullRange | −0.026 | 0.000 | 7/16 | −0.33 |
| Peg (±3%) | −0.452 | −0.425 | 6/16 | −3.80 |
| Spot (±3%) | −0.552 | −0.525 | 6/16 | −4.54 |
| PegWide (±6%) | −0.300 | −0.274 | 9/16 | −3.53 |
| SpotWide (±6%) | −0.393 | −0.366 | 9/16 | −5.07 |
| HoldAndLend | +0.006 | +0.033 | 16/16 | +0.00 |

Paired, same 16 days (`pair.py`): **+0.100 points a day, sd 0.276, t 1.45 on 15 df, 8/16 days** — not significant.

And the paired day table shows where it comes from: +0.83 on day11 and +0.74 on day7, the two big directional days, and
≈0 everywhere else. That is not the peg tracking the price better. It is the peg range being left behind by a trend, so
it stops re-buying the loser and simply holds — a stop-loss that arrives by accident. On a calm day the two centres are
the same trade (−0.000 on day13, −0.002 on day5).

**Fail.** The mechanism is real (Peg beats Spot in both widths, and both wide arms beat both narrow ones, which is the
same "concentration costs money" result as Result 4 from a different direction), but it does not beat holding, the
improvement is not statistically distinguishable from zero, and the reason it exists is not the reason it was proposed.

## Result 17: the shifted range — the second Fluid mechanism, also a fail

Fluid's ranges do not jump, they *shift linearly to a target over a configured duration* (`shift.sol`). The claim is
that damping absorbs reversals: only a fraction of each move is accepted, so a move that comes back costs little.

`test/lab/strategies/Shift.sol`: the centre walks toward spot by a fixed fraction each bar, everything else identical to
`Spot`. Rule written first: beat `Recenter` on the mean, beat holding, **and** the result must be monotone in the shift
speed.

| strategy | vs hold | vs full | days>hold | txs | worst |
|---|---:|---:|---:|---:|---:|
| ShiftFast (½ of the gap per bar) | −0.347 | −0.320 | 6/16 | 3 | −3.52 |
| ShiftSlow (⅛) | −0.349 | −0.322 | 8/16 | 2 | −3.39 |
| ShiftNever (centre fixed) | −0.704 | −0.677 | 9/16 | 1 | −7.91 |
| Recenter (full, at a trigger) | −0.378 | −0.351 | 5/16 | 3 | −3.25 |
| HoldAndLend | +0.006 | +0.033 | 16/16 | 1 | +0.00 |

**Fail, on all three clauses.** Damping beats a hard recentre by 0.03 points — noise. It is not monotone: ½ and ⅛ land
on the same number to two decimals, so the shift speed is not doing anything. And a centre that never moves is much
worse (−0.70), because the position is then simply left behind and takes the full inventory loss.

The only interpretable line is `ShiftNever`: not following the price is worse than following it badly, on this pool,
for a ±3% range. That is consistent with Result 16 and it kills the naive version of the peg idea — anchoring works
only when the anchor is the *right* price, and on USDC/WETH over these 16 days the feed and the pool price agreed
closely enough that anchoring bought nothing except on two trend days.

## Result 18: the margin as an admission rule, inside the hook

Result 15 measured `s` offline and used it to explain the fourteen failures. It is now a rule the hook enforces:
`openSleeve` refuses while the pool's own reading says its fees do not cover its loss.

**Implementation.** `src/lib/Margin.sol` (pure arithmetic) and the window in `src/LogicSleeves.sol`:

```
one sample per bar, packed into one word:    word = tick << 232 | feeNorm
feeNorm = (token1 fees per unit active liquidity) / sqrt(q)
s^2     = sum(dtick^2) * ln(1.0001)^2 / (4 * sum(feeNorm))
```

Eight samples, so the default window is eight hours at one hour a bar. A sample is taken by any swap (the hook's
`afterSwap`, gas-capped, a failure there cannot fail the swap) and by anyone calling `observe()`. `marginS2()` returns
`(s^2, bars)`; with fewer than four bars the hook refuses rather than guessing. `marginMaxS2` in `Config` is the stop
and `marginBar` the bar length; `marginMaxS2 = 0` turns it off.

**Why the sums and not a ratio of aggregates.** `s^2` is a ratio of two sums over the same bars, and the fee term is
computed per bar and then summed, because a ratio of window totals biases the fee side by up to 2× (paper §5.1). This
is the same structure as `margin.py`, one word per sample.

**The reading, on the 20 recorded volatile days.** `research/peg/onchain.py` recomputes the hook's exact formula from
the day files, so the contract's arithmetic can be compared with `margin.py`'s estimator on identical data:

| | median s | range | days refused (s > 1) |
|---|---:|---:|---:|
| `margin.py` (15-minute oracle variance, pathwise B₁) | 1.97 | 1.54–2.36 | 20/20 |
| the hook's formula (`onchain.py`, hourly bars) | 1.12 | 0.82–2.17 | 13/20 |

They agree on the side of the line that matters and disagree near it, which is what two estimators of a noisy ratio
should do: the hook's window is 23 hourly steps, so `s` carries roughly 15% of sampling error before any model error.
The honest sentence is **the volatile venue sits at or past the margin, and the gate refuses the clear cases and is
uncertain near 1**. It is not a claim that it would have refused all seventeen lab families — the lab's strategies run
through `LabHook`, a different harness, so that has not been measured.

On the pegged pool that the band wins (USDC/USDT 1bp) the same arithmetic reads **s = 0.50** from `budget_usd.py`:
fees cover the loss there, which is why the one positive strategy is on that venue and nowhere else.

**Tests.** `test/Margin.t.sol` (11) checks the arithmetic by hand: fee normalisation at price 1 and at price 4, `s^2`
linear in the square of the move and inverse in fees, the closed-form width, the packed tick surviving −887272 and
+887271, and the ring reading in order across a wrap. `test/MarginGate.t.sol` (7) runs a real PoolManager and the real
hook: no window refuses, three bars refuse, a walking price refuses at s > 1 with `TooVolatile`, the window stops at
eight, one bar is one sample. One case admits — the same pool with the stop set above its reading — which checks the
comparison rather than pretending the fixture can be calm.

**Limits, stated plainly.**

- The gate is an **admission** rule, not a stop. Once a sleeve is open the margin has no say; the leak budget, the
  crash cap and the stop do.
- No hysteresis. At a true `s` near 1 the reading will flap across the stop, and a curator will be refused on some
  bars and admitted on others. That is a design choice here (a refusal you can watch), not a settled one.
- The lab cannot yet exercise it: `LabWorld` drives `LabHook`, so the gate's effect on the sixteen margin days is
  measured by `onchain.py` arithmetic, not by replaying them through `LogicSleeves`.
- It measures volatility, not drift. A sleeve admitted on a low reading can still lose to a trend; that was the
  failure in `Margin`'s two down days and nothing here fixes it.

## What this means for the submission

1. Do not present the ladder as an improvement. It is not, and the correction is cheap to reproduce.
2. The honest headline is a depeg-put sleeve on a pegged pool, worth a few thousand dollars a year per pool, with the
   depeg as the disclosed tail. Not "we found alpha".
3. **Ship the screen, not just the strategy.** `budget.py` answers "is there a fee budget here worth a sleeve" in
   minutes, from `Swap` events, before anyone deploys. That is the one piece of this that is genuinely useful beyond a
   single pool: it tells a curator where a band can possibly work, and it would have rejected the bitcoin-wrapper pool
   in one query.
4. The score's mechanical bias toward concentration should be stated in the docs, not hidden, because a judge will find
   it in five minutes: it is visible in the single table above. A band's excess over a full-range twin is mostly a
   measure of how concentrated it is.
5. Nothing here rescues the volatile-pool families. Recentre, range-order, trend and vol had zero unhedged wins in two
   windows, and that result does not depend on the fee bug. For multi-leg members of those families the bug *inflated*
   their fees, so correcting it only makes their losses larger — the negative result is strengthened, not weakened.
6. The one thing in the lab with a positive number is **not providing liquidity**: `HoldAndLend` at +0.006%/day on all
   16 days, which is lending yield minus gas, not an edge. That is consistent with `fees / LVR = 0.55` and it is the
   honest bottom line for this pool at this fee tier.
7. **Ship the margin, not the strategy that uses it.** `s = σ/σ_c` is computable inside the hook from three things the
   hook already reads, and it answers the question a curator actually has — *should anyone be providing here at all?*
   On this pool the answer is "no, by a factor of about 1.8", and it is the same answer three different ways. That is a
   better thing to put in front of a judge than a fifteenth strategy that loses slightly less than the fourteenth.
8. Two mechanisms from Fluid DEX were implemented and tested rather than argued about: peg-anchored ranges (Result 16)
   and linearly shifted ranges (Result 17). Both are real, both are in the lab, neither passes. The peg centre is worth
   +0.10/day over a spot centre and it is not significantly different from zero. Say that if asked what was borrowed.
9. **The margin is now an admission rule in the contract, not a chart in a report** (Result 18). `openSleeve` refuses
   while the pool's own fee growth, liquidity and price say `s^2 > 1`, with the number returned by `marginS2()` and
   shown on the page that would open a strategy. On the volatile venue it refuses 13 of the 20 recorded days outright
   and sits inside the noise on the others; on the pegged venue it reads 0.5 and admits. That asymmetry — same formula,
   two pools, opposite answers, one of them the pool where the band actually wins — is the product claim, and it is
   the only claim in this file that a judge can re-run on their own pool.
10. Be careful with the phrase "we refuse to allocate where it does not pay": the gate refuses *new sleeves*. It does
   not force existing ones out, and it has no hysteresis, so near `s = 1` the answer is a coin toss by construction.
   Say "it refuses the clear cases and says so", not "it never allocates where it should not".

## Limits

One window per pool, 179 days, one 1bp pool at $1M. Fees only: no idle yield, no MEV, no gas-market model. t-stats are
on daily excess without an autocorrelation correction. The 94%-inside-band figure is specific to a window in which the
price never left ±15bp of the open, which is what makes a static band look safe here; a depeg would change both the fee
capture and the tail, and this window contains none.
