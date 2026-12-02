# StableLadder: why it does not beat StableBand (finding recorded 2026-12-02)

`src/periphery/StableLadder.sol` holds three nested ranges around one centre — by default 50% at `halfTicks[0]`,
30% at `halfTicks[1]`, 20% at `halfTicks[2]`. It exists because of an argument that sounded right: fee share is
concave in capital, `L/(L_pool + L)`, so splitting money across widths should collect more than putting it all in
one. A replay appeared to confirm it: a ladder scored +0.85 points a year against +0.52 for the best single band.

**That replay was wrong, and the ladder earns the same as a single band.** This note records the error, the correction,
and what it means for whether the contract should ship.

## The error

The replay credited each leg a fee share of `L/(L_pool + L)` computed **independently**. It ignored the sleeve's own
other legs. Because the legs share a centre they are nested, so the narrow leg sits wholly inside the wide one, and
both were paid as if the other were absent. Every multi-leg position was inflated, and the inflation grew with the
number of legs — so the error rewarded exactly what the study was trying to measure.

The correct share is not per leg. At any price, the sleeve's own liquidity is the sum of the legs active there, and
fees split `L_own/(L_pool + L_own)`. `research/peg/pegmodel.py` computes that per piece of each swap's price path. It
reduces to the original single-leg formula exactly, and it is checked two ways in `research/peg/run_corrected.py`:

- splitting one leg into two halves, or four quarters, at the same width changes the result by `0` to the last digit;
- adding a zero-weight leg changes nothing.

## The corrected result

USDC/USDT 1bp, 179 days, $1M, excess in points a year over a full-range twin opened at the same moment:

| shape | old replay | corrected |
|---|---|---|
| single ±15bp | 0.52 | 0.52 |
| ladder 50/30/20 at 0.5x/1x/5x | 0.85 | **0.52** |
| ladder 34/33/33 at 0.5x/1x/5x | 0.85 | **0.51** |
| ladder 40/40/20 at 0.5x/1x/5x | 0.85 | **0.53** |

The ladder's whole advantage was the double-count. `research/peg/stress.py` settles the other half of the question:
a one-block 5% depeg costs a ±5bp band, a ±30bp band and all three ladders the same −9.7%, because at 5% every one of
them is already fully out of range. So the ladder buys no tail protection either.

## Why it could not have worked

Liquidity scales as `L ∝ capital / width²`. The default ladder puts 20% at the widest leg; against 50% at the
narrowest, the wide leg holds roughly `(0.2/0.5) × (w_wide/w_narrow)²` ≈ 250× less liquidity. It therefore contributes
almost nothing to fee share, and it only dilutes the narrow legs when the price sits inside them. A nested ladder
collapses to approximately one band, which is what the corrected numbers show.

## Second, independent problem — found and fixed while checking this

`defaults()` used to set `guardTicks: u * 3`, i.e. three ticks — 3bp on a 1bp-spacing pool — while the comment on the
line above promised a **0.3%** guard. A tick is 1.0001, so 0.3% is 30 ticks, not 3: the code was off by 10×, and the
comment stated the intent. The pool's median absolute deviation from the replayed reference is **7.65bp** (p75 10.35,
p90 12.78), so a 3bp guard trips on ordinary pegged-pair noise: measured on the 179-day window, it would have held the
band only **25% of the time and pulled for 75%**. At 30 ticks it holds 100%, which is what the replay measured and what
the replay assumes.

Both `StableBand.defaults()` and `StableLadder.defaults()` now use `unit * 30`, and `test/StableDefaults.t.sol` pins the
intent rather than the value: the guard must sit above the measured median deviation (8 ticks), below a 1% depeg (100
ticks), and outside the band's own half-width. The example tests had always overridden the guard to 30, which is why the
bad default shipped untested — the override is exactly the signal that 30 was intended.

## Recommendation

Ship `StableBand`, not `StableLadder`. If the ladder is kept for another reason (it is a more interesting example object,
or the weights are wanted as a curator knob), it should be described as **equivalent in expected yield to a single
band**, with more moving parts. It should not be presented as an improvement, and the +0.85 figure must not appear
anywhere in the docs or the app. The guard bug (below) is fixed in both contracts.

## Reproduce

From the repository root, with `research/stable-v2/data/exact.json` the USDC/USDT 1bp segmentized window:

```
cd research/peg
python3 -I pegmodel.py   ../stable-v2/data/exact.json 100   # single bands and ladders, corrected
python3 -I run_corrected.py ../stable-v2/data/exact.json 100 # the two model validations
python3 -I stress.py     ../stable-v2/data/exact.json 100   # depeg tail by width and shape
```

## Limits

One pool, one 179-day window, one fee tier, $1M. The conclusion is about the **shape** comparison on a pegged pair,
where divergence is near zero; on a volatile pair the divergence term is large and a ladder might behave differently,
though the same dilution argument applies. Nothing here is a claim that some other multi-range shape cannot help — only
that this one, at these weights, does not, and that the evidence previously offered for it was a measurement error.
