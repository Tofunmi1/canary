# On-chain-style (endpoint) delta-adjusted scoring vs per-bar baseline (2026-11-16)

Script: research/lab/canary/seg_compare.py. Same Binance ETH year, 25 overlapping 120-day windows, daily epochs. Baseline = hedge reset every 5-minute bar (what the earlier replays used). Endpoint variant = hedge reset only at segment starts (1 h, 6 h, 24 h): score = sum over segments of [dNAV/NAV - delta_start * dR/R], using only segment endpoints. Excess e = candidate - max(incumbent, full twin, range twin), all scored with the same segmentation.

| fee level | segment | corr(e_S, e_5min) | RMS err / sd(e_5min) | sign agreement | adapt avg weight AIMD / BET | adapt reached cap (AIMD) | mal AIMD / BET | static3 AIMD / BET |
|---|---|---|---|---|---|---|---|---|
| fair 0.24 | 5 min | 1.00 | 0 | 100% | 3.56% / 0.41% | 12/25 | 3.43% / 0.28% | 0.02% / 0.23% |
| fair | 1 h | 0.64 | 2.20 | 81.7% | 3.18% / 0.18% | 0/25 | 3.08% / 0.15% | 0.02% / 0.12% |
| fair | 6 h | 0.38 | 3.11 | 73.8% | 2.97% / 0.19% | 0/25 | 2.90% / 0.17% | 0.02% / 0.09% |
| fair | 24 h | 0.31 | 4.06 | 69.1% | 3.10% / 0.15% | 0/25 | 3.04% / 0.14% | 0.02% / 0.08% |
| rich 0.5 | 5 min | 1.00 | 0 | 100% | 9.71% / 9.50% | 25/25 | 9.41% / 8.28% | 0.02% / 0.12% |
| rich | 1 h | 0.63 | 2.13 | 91.3% | 8.83% / 7.39% | 22/25 | 8.54% / 6.45% | 0.02% / 0.09% |
| rich | 6 h | 0.52 | 2.81 | 86.8% | 7.62% / 4.57% | 19/25 | 7.36% / 4.01% | 0.02% / 0.08% |
| rich | 24 h | 0.38 | 3.75 | 83.4% | 6.10% / 2.99% | 18/25 | 5.90% / 2.63% | 0.02% / 0.07% |

## Reading
- The endpoint score is a noisy copy of the per-bar score: correlation 0.3-0.64, error 2-4 times the baseline's own standard deviation.
- Why (derivation, not tested separately): per-bar hedged return is about (1/2) sum Gamma_j dR_j^2 (realised variance times gamma, i.e. LVR) plus fees minus costs; the endpoint version replaces realised variance sum(dR_j^2) with (sum dR_j)^2 over the segment. Same expectation, much larger variance, and gamma is large for concentrated ranges.
- What survives: the null test (static3 gets about 0 at every segmentation), the inability to tell a rugger in advance (unchanged), and weights still ordered by true quality.
- What degrades: detection power. Good-candidate capacity falls 25-70% under the betting rule (rich pool 9.5% -> 3.0% at 24 h); under AIMD cap-reaching drops (fair 12/25 -> 0/25).
- Not tested here: oracle noise (the claim that a delta-matched benchmark cancels oracle error to first order is argued, not measured); segment boundaries at real intents.

## Candidate fix (untested): measure realised variance on-chain
The pool's own hook sees every swap. Per swap, the hedged P&L of a position with in-range liquidity L is a closed form of the pre- and post-swap sqrt prices (convexity term, of order L (sqrtP1 - sqrtP0)^2), so a sleeve's gamma loss can be accumulated swap by swap in afterSwap from pool prices, with no oracle sampling and no dependence on when someone pokes. Together with exact fees (feeGrowth) and exact costs (leak ledger) the score becomes fees - costs - accumulated convexity loss, all on-chain quantities. Open: gas per swap for several sleeves and ranges; behaviour when the hook is not the pool's hook (Arrakis-executor mode); manipulation via self-trades (each swap pays fees).
