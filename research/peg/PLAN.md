# A second peg pool, and whether the band width can be derived instead of searched

Rules written 2026-12-02, before any data on the new pool was fetched.

## Why this round

The 256-run sweep found 7 unhedged winners (raw excess over the full-range twin, t >= 2). All 7 were static bands on
pegged pairs. Every active family (recentre, range-order, trend, vol) had zero unhedged wins in two separate windows.
So the only question left with evidence behind it is: **are there more pegged pools where a band wins, and can the
width be worked out from the pool's own numbers rather than by trying a grid and keeping the best.**

The second half matters. The ladder was picked from 14 versions on one pool, so its +0.74 vs +0.52 may be selection.
If a width can be *derived* from the pool's excursion distribution and fee volume, and the derivation agrees with the
measured optimum out of sample, then the search procedure is the product, not any one band.

## Data

Pool: USDC/USDT 1 bp (spacing 1), 180 days — already on disk (`research/stable-v2/data/exact.json`), the pool the
ladder was found on. Second pool: **WBTC/cbBTC 1 bp (spacing 1)**, same window, fetched fresh, exact per-tick
liquidity (segmentized). Chosen because it is the highest-traffic pegged pair for which Canary supports both tokens:
`wstETH/ETH` and `ETH/WETH` are native-ETH pairs and native ETH is explicitly unsupported.

`USDC/DAI` (14 swaps/day) is a reserve if the bitcoin wrapper pool turns out to be too thin to judge.

## What counts as a winner

Excess APR over a full-range twin opened at the same time, in points a year, $1M, 0.1 bp cost + $5 gas per change.
A **winner** needs all of:
1. Excess > 0 in the whole window AND in both halves separately.
2. t >= 2 on daily excess (the same test used in the 256-run sweep; autocorrelation uncorrected, stated as a limit).
3. No more than 20 position changes in the window.

## Rules for the width derivation

4. **Baseline first.** If static +-5bp and +-10bp are not both positive in both halves on the new pool, that pool has
   no band edge and nothing else about it counts. Report it and stop.
5. **Derived width.** For each pool, measure the distribution of |log price - log open| and the fee volume, and
   compute the predicted optimal half-width as the one where marginal fee concentration equals marginal divergence.
   The predictor must be written down and run BEFORE the grid result for that pool is looked at on the second half.
6. **Out of sample.** Derive on the first half of each pool's window, predict the width, and check it against the
   measured excess curve on the second half. A derivation that only agrees in-sample is not a result.
7. **Transfer.** The ladder's shape (50% at 0.5x the best static width, 30% at 1x, 20% at 5x) is applied to the new
   pool unchanged. If it beats the best single static band there in both halves, the shape transfers; if not, it was
   selection on the first pool and says so in `docs/STABLE_LADDER.md`.

## Limits to state with any result

One window per pool, two pools, one peg family each. No depeg of consequence in either window unless one is found and
then it must be reported. Fees only: no idle yield, no MEV, no gas-market model. t-stats use daily excess without an
autocorrelation correction. The derived width is a rule of thumb from one asset class until it has been tried on a
third peg.

---

# Results (2026-12-02), recorded against the rules above

Full write-up with tables: `RESULTS.md`. Summary of how each rule fared:

* **Rule 1 (both halves):** met by the single static band only. ±10bp and ±15bp are positive in both halves (0.38/0.51
  and 0.37/0.55).
* **Rule 2 (t >= 2):** met, t 4.3 to 6.4.
* **Rule 3 (<= 20 moves):** met trivially, 0 moves. A static band never acts.
* **Rule 4 (baseline first):** static ±5bp and ±10bp are both positive on this pool, so the pool passed the gate.
* **Rule 5 (derived width):** **failed**, in an instructive way. The first-half-derived asymmetric band (8.6bp down /
  3.0bp up) beat symmetric on the first half and lost badly on the second (0.19 vs 0.55). The first half's sd was
  3.2bp against 10.9bp in the second; the derivation fitted a quiet regime. Rejected out of sample.
* **Rule 6 (out of sample):** applied to the asymmetry, rejected it.
* **Rule 7 (transfer):** **the ladder does not transfer, because it was never real.** See below. The second pool never
  reached the test: WBTC/cbBTC 1bp failed rule 4, because its entire fee revenue over the window was about **$25/year**
  and every width lost — so by the rule as written that pool has no band edge to transfer anything to. The
  reconstruction was verified first (0.99989 of actual swap input, 99.93% of swaps within 1%), so this is the pool, not
  the data prep. The class the fee bug actually biased against — disjoint ranges — was tested separately and is worse
  than the plain band (`RESULTS.md` Result 7); the two touching halves score exactly the same as one band of the same
  width, so it is the gap that costs, not splitting.

## The result that invalidates the ladder

The ladder comparison was run on a fee model that ignored the sleeve's own other legs (`fees_range` credits each leg
`L/(L_pool+L)` independently). Corrected in `pegmodel.py`: the sleeve's share is computed per piece of the price path
with its own active liquidity summed. Validated by splitting a leg into halves and quarters (no change to the last
digit) and by a zero-weight leg (inert). Under the corrected model the ladder gives **0.52** against 0.52 for a single
±15bp band — identical, not better. The 0.85 figure was the double-count.

So rule 7's answer is not "the shape did not transfer"; it is "the shape had no advantage on the pool it was found on".
`StableLadder` should not be shipped as an improvement over `StableBand`.

## The limitation that matters more than the width

Excess is approximately *the pool's fee revenue divided by your capital*. On this pool the whole fee stream is about
**$8,700/yr**, and the band captures 60% of it at $1M and 80% at $10M, and cannot exceed ~94%. The strategy is real but
capped at a few thousand dollars a year per pool. It is a short depeg put: the premium is fee share, the risk is a
depeg, and this window contains no depeg.

Related, and it should be stated rather than left to be found: on a stable pool **every** width from ±1bp to ±100bp has
positive excess against a full-range twin. A concentrated band captures more of the same fee stream than a full-range
twin by construction. So "positive excess over the full-range twin" measures how concentrated the sleeve is before it
measures skill. The volatile-pool families are different — there divergence offsets the fee gain, which is why those
had no unhedged winner — but for stables the yardstick is mechanical.

