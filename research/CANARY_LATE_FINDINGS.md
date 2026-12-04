# Canary: proportional deposits, the probe position, poke timing and the second source (2026-11-25)

Follow-up research after the owner asked "isn't that what LPs are for?" about shares, and after rereading the earlier design for anything else that needed proper checking. Four items. Nothing here is committed or approved; picks are [P].

Labels: [M] measured in our files or code, [D] derived, [W] web source (secondary where noted), [P] proposal, [?] open.

Scripts and outputs (in `research/lab/real/pools/`): `proportional_research.py` / `o_proportional_research.txt`, `extra_research.py` / `o_extra_research.txt`. The Foundry experiments are in `research/lab/foundry/ProbeAndDepositResearch.t.sol` (run against the real PoolManager through the test routers; the numbers below are copied from its logs).

---

## 1. Proportional (v2-style) deposits instead of NAV-priced deposits

**Idea.** A depositor supplies a fraction `f` of every asset the hook holds (idle tokens and the amounts each position needs for `f` of its liquidity), and receives `f` of total shares. No price is used at all. Withdrawal is already proportional (exit in kind).

**Precedent [W].** An Arrakis modular-vault audit (ChainSecurity) describes the public module's deposit as taking a *proportion* that scales the current reserves so the token ratio stays fixed, and says withdrawal also preserves the ratio. I found nothing usable on Gamma or Charm deposit mechanics in this session. The failure mode of the other design is documented: a Visor Uniswap v3 vault minted LP tokens at about 68 times the proper rate for a single-sided deposit priced at a manipulated pool spot; a Beefy review lists the same four steps (move the price, deposit, move it back, withdraw).

**Can a price push profit against a proportional deposit or exit? [M]** Exact token accounting through the swap integrals (a first version of the script used a shortcut that assumed the push and unwind swaps cancel; it overstated the gain and was discarded). Setup: full-range background plus the hook's concentrated position, price pushed up to 35% either way, exit of all of the hook (worst case, the attacker owns every share) or a 30% share, or a deposit-side cycle. Over hook positions from tight to full range, hook shares of the in-range liquidity from 1% to 90%, fee tiers 0.05% and 0.30%:

- exit-side, attacker owns all shares: best P&L **-0.000008%** of the hook's value (every case negative);
- exit-side, attacker owns 30%: best P&L **-0.000023%**;
- deposit-side cycle: best P&L **-0.000056%** of the deposit.

Reading: value is conserved. After the attacker restores the price the pool is in the same state it started in, so the only thing they can lose or keep is fees; removing liquidity at a pushed price and unwinding on the reduced liquidity returns exactly what the push gained. An earlier fork test already showed the same thing for withdrawal (spot pushed to tick 450, arbitraged back, withdrawal equal to the reference value). This is the opposite of the NAV-priced deposit, where the extractable edge is first-order in the lag (up to about 25 bp, section 5 of `CANARY_DECISIONS_RESEARCH.md`).

**Gas [M, through the test router, router overhead included].** Open a new position 234.7k; add to an existing position 53.8k (93.6k when fees have accrued); remove 20% of a position 45.0k. Six positions (five sleeves plus the reserve) is about 0.32M to 0.56M for the adds; the NAV-priced path is about 0.27M to 0.31M (a five-sleeve valuation is the 215k measured for `poke`, plus one add). So proportional is roughly 1 to 2 times the gas.

**Fees on add [M].** Adding liquidity to an existing position hands the accrued fees back to the caller inside the same call: the add's delta was net of 1.61e15 of fees, matching the estimate from fee growth, and an immediate zero change returned 0. So the hook receives every position's fees as credit during a deposit; they must be counted in the pro-rata (collect first, then compute the amounts).

**Interaction with the absolute caps of spec item 9 [D].** A proportional deposit scales every position, including capped sleeves, by `1 + f`, so a sleeve sitting at its absolute cap overshoots by `f`. A deposit therefore needs a top-up step: shrink each sleeve above its cap back to the cap and move the excess to the reserve (about 45k to remove plus 54k to 94k to add per affected sleeve; the reserve add leaves token dust idle). NAV-priced deposits go only to the reserve, so caps are unaffected.

**Other effects.** (a) No oracle is needed, so deposits can stay open in Degraded or Frozen mode (the cap top-up needs the reference and can wait for the next poke; overshoot is bounded by `f`). (b) NAV is still needed for the fee base and the curator leak check; it is no longer needed for share pricing. (c) The depositor must bring both tokens in the pool's ratio; one-sided deposits go through a swap outside the hook at the depositor's own risk. (d) Flow-free scoring: every sleeve's epoch snapshots scale by `1 + f`.

**Pick [P]: proportional deposits.** It removes the only first-order extraction channel instead of bounding it (2.5 bp or 15 bp residual under conservative pricing), matches an audited precedent, and frees deposits from the oracle. The cost is the cap top-up step, roughly 1 to 2 times the gas, and a two-token deposit. If you prefer less moving code, the fallback is the NAV-priced deposit with conservative pricing from the previous research. `[?]` Your call; it changes stage 3 (vault core) and the spec's item 9 wording.

---

## 2. Own-entry control: a 1-wei probe position instead of the fee meter

**Background.** The earlier notes (`research_notes/.../meter_and_architecture_innovations.md`, inference I1) proposed registering a control range, snapshotting native Q128 inside growth, and retaining the boundary ticks; it was marked design-only and untested. The current meter costs every swap about 54,000 gas and needs a separate contract and an aligned bucket grid.

**Experiment [M, local PoolManager through the test routers].** A real position sits on the range, then leaves (the sleeve moves away); price stays inside the range the whole time, so the inside growth over the window must equal the global growth over the same window. Global growth was made nonzero before the ticks were first initialised (an earlier run without that did not discriminate and was discarded).

| | Inside growth delta | Global growth delta | Equal? |
|---|---|---|---|
| No probe (ticks cleared when the sleeve left) | 21.41e33 | 12.22e33 | **no, 75% too high, silently** |
| With a 1-wei probe on the same ticks | 12.22e33 | 12.22e33 | **yes, exactly** |

**Cost [M].** Opening the probe on new ticks: 229.7k gas, once per declared range. A swap that crosses the probed boundary: 96.0k gas against 51.0k without it, about **+45k, paid only by swaps that cross that tick**. The meter is about +54k on every swap. A sleeve opened on already initialised ticks cost 79.7k against 229.7k.

**Risks carried over from the notes.** The reading is valid only while a position keeps the boundary ticks initialised; removing the probe clears them, and re-initialising must start a new validity version rather than splice a gap. The probe is real capital (1 wei of each token) and changes the path negligibly. Not yet tested: a mainnet fork, both swap directions, exact boundary equality, protocol-fee rounding, shared boundaries between sleeves, last-depositor exit, retirement.

**Pick [P]: one 1-wei probe per declared opening range, held until the sleeve is closed; drop the bucket meter, its separate contract, its aligned-bucket constraint and its transient-slot caching.** Run the untested cases above as the first tests of that stage. This turns stage 5 from large to small.

---

## 3. Poke timing: how much can the choice of moment move a score? [M, analytic]

Excess `x` of a centred sleeve (no fees) after the price moved by `m` over an epoch, and the change in `x` when the reference at epoch end differs by `eps`:

| Range half-width | Epoch move m | x | eps 0.1% | eps 0.3% | eps 1% |
|---|---|---|---|---|---|
| 0.01 | 2% | -74 bp | -5.1 bp | -15.1 bp | -50.4 bp |
| 0.05 | 2% | -20 bp | -2.0 bp | -6.4 bp | -24.8 bp |
| 0.05 | 5% | -121 bp | -5.1 bp | -15.3 bp | -51.0 bp |
| 0.20 | 5% | -29 bp | -1.2 bp | -3.7 bp | -13.2 bp |

Reading: the hedge cancels the first-order effect only at the start of an epoch. Once the price has moved and the sleeve's delta differs from where it started, the score moves by up to about **half of the reference difference** (about 15 bp for a 0.3% shift, a third of the 50 bp clip, against a daily excess sigma of about 30 bp). So the timing game is real but bounded.

**Mitigation [P], in order of simplicity:** score at the latest oracle round's own price (not the time of the poke); a cooldown between scored pokes; reward the first valid poke so keepers race and the choice shrinks to seconds. A stronger version scores at a fixed grid of oracle rounds regardless of when the poke happens, at the cost of historical-round reads. Residual risk after the simple version is at most half the price move between two keeper opportunities.

---

## 4. Is the second price source (30-minute TWAP pool) needed? [M, proxy]

**Idea.** Use the pool's own spot, compared with the feed, as the disagreement signal; the spec rejected the pool's own TWAP only as the *reference*, not as a *detector*.

Normal operation, Binance 1-minute proxy with a feed rebuilt as 0.5%/1h and pool spot sitting at the edge of its no-arbitrage band, three 181-day windows, `|pool spot / feed - 1|`:

| | median | p99 | max | minutes above 100 bp |
|---|---|---|---|---|
| ETH, 0.05% pool | 11.2 bp | 42.8 | 45.0 | 0.0000% |
| ETH, 0.30% pool | 13.3 bp | 30.0 | 30.0 | 0.0000% |
| BTC, 0.05% pool | 8.6 bp | 41.7 | 45.0 | 0.0000% |
| BTC, 0.30% pool | 12.5 bp | 30.0 | 30.0 | 0.0000% |

Injected fault: the feed posts a price 3% too high for 10 minutes while the market is unchanged: the deviation was 285 to 311 bp and was flagged at `tau = 200 bp` in 10 of 10 minutes; the largest normal-time deviation in the same data was 45 bp.

**Reading.** A threshold between about 100 and 200 bp has no false alarms in the proxy and catches a feed fault of 1.5% or more immediately. A pool push cannot hold a false alarm beyond the block it is made in, and that only blocks that block. Caveats: the proxy assumes instant arbitrage (real blocks and gas make deviations somewhat larger), thin pools can deviate more (the revenue floor already excludes those from candidates), and a feed that is wrong while the pool is also moved to match is not covered.

**Pick [P]: drop the separate TWAP source.** Degraded = feed older than the staleness limit, or pool-versus-feed deviation above `tau` (150 to 200 bp). That removes the second source, the per-pair v3 pool, the observation-cardinality caveat and its research items, and simplifies the mode machine to one input pair.

---

## 5. Shares: why not isolated per-depositor Uniswap positions (the "shareless" route)? [M]

**Question.** Depositors' value already lives in Uniswap liquidity. The earlier note `UHI11_THEME_FIT_AND_SHARELESS_DESIGN.md` showed a shareless shape: one isolated v4 position (own salt) per deposit lot, with a curator batch applying the policy to opted-in lots, recommended there only for a small test cohort. What does it cost for Canary, which reweights sleeves at every poke?

**Measured [M], inside one unlock (as the hook would run it), gas.** Source: `research/lab/foundry/ShareslessBatchCostResearch.t.sol`.

| | Move the range | Small size change | Open |
|---|---|---|---|
| Pooled, one position | 118.5k | 27.3k | 106.1k |
| Isolated lots, 1 depositor | 172.4k | 36.3k | 182.5k |
| 3 depositors | 201.9k | 56.6k | 181.2k |
| 10 depositors | 588.8k | 160.5k | 466.4k |
| 50 depositors | 2,799k | 754.7k | 2,095k |

About 55k per depositor to move a range and 15k per depositor for a small size change at scale: at 50 depositors that is 24 times and 28 times the pooled cost. Linear extrapolation (not measured): 500 depositors need about 28M gas for one range move. Canary changes weights at every poke, so resizing every lot's slice of every sleeve would repeat at each poke.

**Pick [P]: pooled internal share ledger** (what the prototype and the locked design used). Shares are the record of who owns which fraction of hook-owned Uniswap positions; with proportional deposits there is no share price to defend. Isolated positions would also change how sleeves, absolute caps and scoring work (all pool-level). An ERC-20 wrapper can be added later without changing the vault. This **reverses my earlier pick of an ERC-20 in a separate contract** (`CANARY_DECISIONS_RESEARCH.md` section 4), which rested on a composability argument nobody has shown to matter.

## What changes in the plan if these picks are accepted

- **Stage 3, vault core:** proportional deposits with a cap top-up step instead of NAV-priced shares, on a pooled internal share ledger (no ERC-20, no isolated accounts); NAV remains for the fee base and the leak check only; deposits can stay open in Degraded.
- **Stage 5, own-entry meter:** a 1-wei probe per declared range instead of the meter (large to small).
- **Stage 6, oracle and modes:** no second source; Degraded uses pool-versus-feed deviation.
- **Stage 7, poke rules:** add the cooldown and first-poke reward; score at the round's price.
- **Decision 5 of the owner decisions:** replaced by proportional deposits (or kept as the fallback).

## Still open after this

- The probe cases not yet tested (fork, both directions, endpoints, protocol-fee rounding, shared boundaries, retirement).
- The proportional-deposit cap top-up has not been built or measured end to end.
- All price-lag and pool-deviation numbers use a rebuilt feed and an idealised pool-price model; real feed latency and real pool prices need live data.
- The exact-accounting simulation uses a single hook position, a constant true price, ignores gas, and ignores the attacker's LP fee income (which would only reduce the already negative result).
