# Real-data replay: curator-quoted venue vs the real USDC/WETH 0.05% pool

Date run: 2026-11-16. Scripts: `research/lab/fetch_replay_data.py`, `fetch_block_ts.py`, `replay_blockmodel.py` (final), `replay_edge.py` (superseded, biased, see below).
Data (not committed, in the session scratchpad): 16,399 real swaps over 2.00 days (about 8,630 blocks with swaps), $419M volume, exact block timestamps; Binance ETHUSDT 1-second closes as the external price.

## Results [S-real data, model-based]
- Real pool LP edge vs Binance at block time (fees minus adverse selection): about **-$10.6k/day = -0.51 bp of volume**. LPs roughly broke even versus a rebalanced benchmark.
- Block-aggregate model (volume split into informed = depth x net price move, and noise = the rest) applied to the real pool predicted -$89k/day: **it overstates informed loss ~3x** (kappa = 0.33). So uncalibrated curator numbers are conservative.
- Curator-quoted venue (mid = external price `a` seconds old, spread h, same noise volume and depth). Gain over the realized real pool, USD/day, calibrated / uncalibrated:

| info age a | h = 1 bp | h = 2 bp | h = 4 bp |
|---|---|---|---|
| 0.5 s | +15k / +12k | +21k / +20k | +33k / +32k |
| 2 s | +13k / +7k | +20k / +16k | +32k / +30k |
| 6 s | +4k / -20k | +13k / -6k | +28k / +16k |
| 12 s | -11k / -67k | -0.6k / -46k | +18k / -13k |

Gas per update per block: about $1,080/day on L1, $14/day on L2 (assumed unit costs).

## Reading
- An edge exists only when the quote's information age is a few seconds or less. At 12 s (Ethereum block time with no ordering priority) it disappears unless the spread is about 4 bp, close to the real pool's 5 bp fee.
- Order of magnitude when it exists: +0.6 to +1.6 bp of volume (+$13k to +$33k/day on ~$210M/day).

## Biases and limits (do not skip)
1. First attempt (`replay_edge.py`) split flow by per-trade gap, which mechanically selects LP-favourable trades as noise. It showed +$44k to +$151k/day. **Discard it.** An earlier version of it also had a timing bug (information age off by ~11 s).
2. Block model fails uncalibrated validation (8.4x off). The single kappa is a patch, not a proof. Informed share is inferred, not observed.
3. Noise volume held at actual. A tighter quote would attract more flow, and informed flow would adapt. Not modelled.
4. Binance ETHUSDT used as external price: USDT/USDC basis ignored; block timestamps are exact but transaction time within a block is unknown.
5. No inventory risk, no MEV ordering. In practice stale-quote sniping happens before a permissionless quote update in the same block, which is why information age ~12 s is the realistic L1 figure.
6. Two days, one pool, one period.
