# Held band: a new replay pass, not a new strategy

**PASS (2026-12-03)** against the frozen [rules](PLAN.md). A static ±15 bp band on Arbitrum v4 USDC/USDT0 (1 bp fee)
beat both full range and simply holding its initial tokens, after the assumed costs. This transfers the existing
pegged-pair shape to a different pool and an untouched 180-day window. No active or volatile strategy was tested.

## Net results at $100,000

One entry at tick 8 with bounds `[-7, 23]`; one exit 180 days later. Nov 20, 2025 through May 18, 2026 UTC.
Each LP pays $5 plus 1 bp at each end; holding has no cost. No hedge, re-centre, lending, or curator fee.

| USD marks | Held band | Full range | Hold the starting tokens |
|---|---:|---:|---:|
| Ethereum (primary) | **$100,122.77** | $99,962.83 | $99,991.14 |
| Arbitrum (cross-check, same market history) | **$100,130.88** | $99,972.14 | $100,000.57 |

All excess numbers below are percentage points/year, simply annualized. There is no new entry at the midpoint.

| USD marks / benchmark | All 180 days | First 90 | Last 90 | 7-lag Newey–West t | All, with half the band's fees |
|---|---:|---:|---:|---:|---:|
| Ethereum / full range | +0.324 | +0.356 | +0.292 | 3.60 | +0.159 |
| Ethereum / holding | +0.267 | +0.301 | +0.233 | 2.70 | +0.102 |
| Arbitrum / full range | +0.322 | +0.353 | +0.290 | 3.45 | +0.157 |
| Arbitrum / holding | +0.264 | +0.298 | +0.231 | 2.54 | +0.099 |

The pass is narrow against holding: +0.264 to +0.267 against a +0.250 floor. Halving the fees still beats both
benchmarks, as required by the sensitivity check; it **does not** retain the original +0.250 margin.

## What it is worth, and what it is not

- The band earned **$162.71 in swap fees** on the Ethereum marks, out of **$243.15** available in the entire pool. That is
  about **67%** of the recorded LP fees; full range earned **$1.62**. Added liquidity this large might change the swap
  path or routing. The replay keeps both fixed, and the fee haircut is not a substitute for an execution model.
- The band was out of range at **0/180 UTC closes** and at the end of **0.052% of Arbitrum blocks**. Post-swap spot
  prices briefly ranged from **0.6965 to 1.0864 USDT0 per USDC**. The independent daily marks stayed much closer to
  parity (0.999277–1.001851 on Ethereum, 0.999191–1.001898 on Arbitrum); this is not a test of a lasting depeg.
- In a modeled 5% depeg of either token from entry, the band loses **4.95–4.98%** of its principal before fees,
  versus **2.53%** for full range. At this size that is about **$5,000 of loss** versus **$123 of net profit** in
  the whole test. This is a small fee result, not evidence of manager skill or a reason to promise yield.
- The study tests a passive position in a no-hook v4 pool. It does not test Canary's margin admission, guard,
  realized hook costs, or any routing, USDT0 bridge, or deployment risks. No test code or settings were changed.

## Audit and reproduction

- All **11,759 swaps** reconciled in tick and active liquidity; **341 liquidity updates** were applied. Gross input
  reconstruction differed by **6 raw units** out of **2,432,157,800,314**, and all swaps met the per-swap tolerance.
  Closing state reconciled. Reconstructed global fee growth matched the chain to reported precision in both tokens.
- All 181 paired daily marks passed the age check. Maximum age: 16.00 hours (Ethereum) and 22.63 hours (Arbitrum).
- The plan was written and hashed before any holdout events or marks were downloaded. No pool, width, capital, cost,
  or pass rule was changed. SHA-256: `35edaf386dbfe0cfec9a8817a7870a7c0dbe202cc5b9617e2a069614de1558f1`.
- Last blocks before opening and closing UTC cutoffs, respectively: Arbitrum **402060762, 464280525**; Ethereum
  **23836544, 25125536**. SHA-256 of the uncompressed inputs:
  - `arbitrum.json.gz`: `86389cad8e43e1924461e21a5862668666ebe6e18bc1fe57a0e17a4d052b2117`
  - `ethereum.json.gz`: `a3b209464051e8b5909900522bf9409b47c5ce0124e67b87603282226109c55c`

From `research/held-transfer/`, with `cast` and Python on `PATH`, set `scratch` to a writable directory outside the repo:

```sh
python3 -m unittest -v
python3 fetch.py arbitrum "$scratch"
MAINNET_RPC_URL='<Ethereum archive RPC URL>' python3 fetch.py ethereum "$scratch"
python3 replay.py "$scratch" --calibrate-only
python3 replay.py "$scratch"
```

The holdout is now seen. Any changes to the strategy need a new, unused dataset for a new verdict.
