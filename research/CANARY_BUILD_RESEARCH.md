# Canary build-time research (2026-11-25)

Purpose: settle every open question that facts, data or arithmetic can settle, before more code is written. Design choices that only the owner can make are listed at the end, not decided here.

Labels as in the spec: [M] measured in our own files or code, [D] derived from numbers we already have, [W] from a web source (secondary where noted), [P] my proposal, [?] open.

Scripts and outputs live in `research/lab/real/pools/`: `epochs_research.py` / `o_epochs_research.txt`, `misc_research.py` / `o_misc_research.txt`. Data: the 27 `sum_*_v2.json` replay summaries (22 pool-windows above the revenue floor, 440 candidate series, 181 daily epochs each). Gas figures are from the slice in `/Users/mac/Work/canary`.

---

## 1. How long should a scored epoch be? [M for aggregated epochs, sensitivity for finer]

Facts that frame it: the 0.5%/1h feed gives a median of **31 oracle rounds per day** (range 20 to 57) [M]. The replays scored **daily**.

### 1a. Longer epochs, direct re-test on the real series [M]
Clip `b = 0.5%` applied per epoch, `M = 50`, 181 days. Cell = promotion probability / median day among promoted.

Null A (raw score re-centred, shows the clip's price):

| Epoch | IR 0 | IR 1 | IR 3 | IR 5 | IR 10 |
|---|---|---|---|---|---|
| 1 day | 4.9% | 8.6% | 18.4% | 34.5% | 71.3% |
| 2 days | 5.4% | 10.7% | 28.4% | 48.9% | 76.9% |
| 3 days | 6.2% | 10.5% | 26.9% | 47.4% | 76.0% |
| 7 days | 6.8% | 12.6% | 31.5% | 52.2% | 77.6% |

Null B (clipped score re-centred, the guarantee's null; bound 1/M = 2%):

| Epoch | IR 0 | IR 1 | IR 3 | IR 5 | IR 10 |
|---|---|---|---|---|---|
| 1 day | 0.7% | 5.1% | 21.4% | 45.1% | 87.4% |
| 2 days | 1.2% | 8.3% | 35.5% | 68.1% | 88.8% |
| 3 days | 1.6% | 6.8% | 35.5% | 71.0% | 86.3% |
| 7 days | 1.5% | 8.9% | 51.0% | 75.2% | 85.9% |

Reading: longer epochs raise power for weak and middling edges and raise false promotion modestly, and promotion is slower (median day 59 to 84 at IR 3 under B). The guarantee holds (null B stays under 2%) at every length tested.

### 1b. Finer epochs, synthetic split [sensitivity, NOT measured]
The replays store daily excess only, so a day is split into `k` steps that sum to it, plus zero-sum bridge noise of relative size `rho` (`rho = 0`: equal steps, unrealistic because the path is predictable; `rho = 1`: intraday noise as large as one day's own sigma over sqrt(k)). `rho = 1` is the plausible case; `rho = 0` is shown only because it bounds the behaviour and exposes a trap.

`rho = 1`, null A / null B false promotion, and power:

| Steps per day | A IR 0 | A IR 3 | A IR 5 | A IR 10 | B IR 0 | B IR 3 | B IR 5 | B IR 10 |
|---|---|---|---|---|---|---|---|---|
| 1 | 5.8% | 19.4% | 35.4% | 71.9% | 0.2% | 16.9% | 43.7% | 88.5% |
| 4 | 0.6% | 16.1% | 48.2% | 81.7% | 0.6% | 8.6% | 54.4% | 85.0% |
| 8 | 0.5% | 17.3% | 50.1% | 83.9% | 0.4% | 7.8% | 56.0% | 86.7% |
| 30 | 0.5% | 17.8% | 50.9% | 85.0% | 0.2% | 8.0% | 55.0% | 85.2% |

Reading, with the mechanism: the betting step multiplies wealth by `1 + kappa*x`. As steps shrink, wealth follows a geometric rate of `kappa*mu - kappa^2*sigma^2/2` per day. With `kappa = 200` and a typical daily sigma near 0.3% the product `kappa*sigma` is about 0.6, so the rule bets above the Kelly size for weak edges. Finer epochs therefore (a) remove the clip's price (null A false promotion falls from 5.8% to about 0.5%, below the 2% bound), (b) cut power at IR 3 (by about half under null B, only slightly under null A), (c) raise power at IR 5 and above.

The `rho = 0` rows show the trap: with equal, predictable steps the false promotion under null A rises to 30% at 30 steps per day, because a perfectly known path turns the update into `exp(kappa*x)`, which is not a supermartingale. A real intraday path is not predictable, so this is not the live risk, but it shows the guarantee depends on each step carrying fresh information.

### 1c. What this means for the epoch definition [D, P]
- The guarantee does not require daily epochs. Both nulls stay under bound from 1 step per day to 30.
- The epoch should not be tied to oracle rounds: at 31 rounds a day the economics of paying for pokes (section 5) make per-round scoring too expensive, and a finer epoch costs power for IR 3.
- **Proposal:** an epoch is one poke. Pokes are paced by the fee gate (section 5), which for a hook with a 5% liquidity share means roughly 4 to 10 scored steps a day. Enforce a minimum of one oracle round between scored pokes so an epoch cannot be sliced.
- Open: because cadence changes selectivity (IR 3 power 17% at 1 step a day against 8% at 8 steps a day under null B), whoever chooses when to poke has a small influence on promotion odds. It cuts toward fewer promotions of weak edges, so it is not a safety risk, but it is a fairness property to state. [?]

---

## 2. How many epochs at the cap before promotion? [M]

Daily epochs, 181 days. Eligibility = wealth at the cap for `m` consecutive epochs. Cell = promotion probability / median day.

Null A:

| m | IR 0 | IR 3 | IR 5 | IR 10 |
|---|---|---|---|---|
| 1 | 5.3% / 51d | 19.6% / 41d | 34.8% / 41d | 71.0% / 29d |
| 3 | 4.7% | 17.3% | 30.9% | 68.4% |
| 5 | 4.0% | 14.9% | 26.6% | 64.2% |
| 10 | 2.8% | 10.9% | 19.6% / 64d | 45.2% / 60d |
| 20 | 1.6% | 6.5% | 10.8% | 25.2% / 75d |

Null B:

| m | IR 0 | IR 3 | IR 5 | IR 10 |
|---|---|---|---|---|
| 1 | 0.6% | 20.6% | 45.3% | 86.9% |
| 5 | 0.3% | 16.5% | 36.0% | 83.8% |
| 10 | 0.0% | 12.7% | 25.6% / 70d | 65.1% / 71d |
| 20 | 0.0% | 7.8% | 14.8% | 35.9% / 83d |

Reading: a streak is cheap insurance up to about 5 epochs (power loss 8 to 9 points at IR 5) and costs a lot beyond 10. Null A false promotion first drops below the 2% bound at m = 20, at a heavy power cost, so a streak is not the right tool for the clip's price; finer epochs are (section 1b).

**Proposal [P]:** state the requirement as **a duration, not an epoch count**: wealth at the cap continuously for about 7 days (about 5 to 10 daily-equivalent epochs). This keeps eligibility independent of how often pokes happen.

---

## 3. Is a freeze worth keeping? [M]

Across 440 candidate series and 91,524 epochs:

| Level | Excess per epoch (vs full-range twin) | Raw return per epoch |
|---|---|---|
| below 0.5% loss | 5.79% of epochs, 74.8% of series | (n/a) |
| below 1% | 0.28%, 30.0% of series | 4.11%, 74.8% of series |
| below 2% | 0.092%, 13.4% of series | 0.98%, 37.7% of series |
| below 5% | 0.013%, 2.7% of series | 0.077%, 10.9% of series |
| below 10% | 0.007%, 1.4% of series | 0.011%, 2.0% of series |

Worst single epoch: excess -49.3%, raw -25.2% (an extreme gap or empty-range artifact).

Reading:
- A raw-loss freeze at 5% would freeze 10.9% of candidate series, and most of that is market direction, not the curator. At 10% it still catches 2.0%.
- Excess losses beyond the stop are rare (13.4% of series ever see 2%).
- A scored loss at or beyond `b` with `c = 1` multiplies wealth by `1 - c`, which is zero: the sleeve's weight becomes zero by the wealth rule itself, and anyone can then reduce it. A separate freeze state adds little for `c = 1`, and for `c < 1` the wealth is cut in proportion.
- **Proposal [P]: drop freeze in v1.** Keep the stop, the clip and the zero-weight outcome.

**Side finding [M]:** the replay recorded **12,229 stops over 440 candidate-windows, about 28 per window, roughly one every 6 to 7 days**. The stop rule fires often, so (a) who calls stop and who pays the gas must be designed (a small reward from the sleeve, or curators stop themselves), and (b) stop cost should be measured in the lifecycle stage. [?]

---

## 4. Fee vesting length [M]

Burn rule from the guide (pro-rata to the part of a tranche's gain that reversed before it vests). Share of minted fee value that survives a vesting window of `V` days, fee on 181 days of excess:

| True IR | Minted (bp of NAV) | V=1 | 3 | 7 | 14 | 30 | 60 |
|---|---|---|---|---|---|---|---|
| 0 | 169.5 | 77% | 62% | 51% | 42% | 34% | 28% |
| 3 | 600.1 | 83% | 72% | 65% | 60% | 55% | 52% |
| 10 | 1,927.2 | 89% | 84% | 81% | 79% | 78% | 78% |

Reading: the vest separates luck from skill. At 14 to 30 days a no-skill curator keeps about 34% to 42% of what luck minted, while IR 10 keeps about 78% to 79%; beyond 30 days little more separation is gained. **Proposal [P]: 14 to 30 days, default 21.** Because the fee on a no-skill curator is already small, the difference is modest in dollars. The spec's rule "notice plus n epochs" can be expressed as this duration.

---

## 5. Poke gate, reward and gas [M for gas and counts, assumption flagged]

**Measured gas of the slice's `poke()`** (Foundry, one `PoolManager`, warm test state): 1 sleeve 68.6k, 2: 87.3k, 3: 129.8k, 4: 172.4k, 5: 215.0k, about 43k per extra sleeve. The finished poke adds oracle reads, the mode check, fee crystallisation and the reward transfer, so expect more; a range of 300k to 658k brackets it (658k is the earlier inline-checkpoint figure). `openSleeve` costs 528k for the first sleeve and 345k each after.

**Fee income per oracle round** (pool-wide fees per day / rounds per day; assumption: `fees_usd_per_day` is pool-wide, it is the sum over all swaps' fees in `judge.py`): median $190, 10th percentile $71, 90th percentile $422.

Gate = fees accrued since the last poke at least 10 times the poke's gas cost, at 5 gwei and ETH $1,800. `s` = the hook's share of pool liquidity.

| Poke gas | Cost | Gate | s = 1%: pass per round / rounds per poke | s = 5% | s = 20% |
|---|---|---|---|---|---|
| 300k | $2.70 | $27 | 0% / 15 | 4.5% / 3 | 68% / 1 |
| 658k | $5.92 | $59 | 0% / 32 | 0% / 7 | 32% / 2 |

Reading: paying for a poke every oracle round would take 28% (300k gas) to 62% (658k gas) of a 5%-share hook's fee income. So **the fee gate is, in practice, the cadence**: a small hook is poked every few to every thirty rounds, and the 6-hour backstop matters for small shares.

**Proposal [P]:** (a) keep the 10x gate as the pacing rule; (b) pay the reward as a **fixed percent of fees accrued since the last poke** (for example 8%, never above the gate's 10%), which needs no gas-to-token conversion and no ETH price; (c) set the gate threshold as a per-class constant (token1 amount) from a measured gas figure; (d) keep a minimum of one oracle round between scored pokes.

---

## 6. Deleverage: shrink or widen? [D, analytic]

Definition used for gap loss: the slice's twin-relative hedged shortfall at a 20% gap (see section 7). Incumbent holds half the pool, budget 2% of the pool; fee income is proportional to in-range liquidity `L` (every in-range position earns the same fee per unit of liquidity).

| Incumbent half-width | Shrink: kept in range, rest to reserve | Liquidity | Widen to fit: half-width | Liquidity | Widen / shrink |
|---|---|---|---|---|---|
| 0.002 | 42% | 105.6 | 0.298 | 2.04 | 0.02 |
| 0.01 | 43% | 21.8 | 0.298 | 2.04 | 0.09 |
| 0.05 | 47% | 5.04 | 0.298 | 2.04 | 0.41 |
| 0.2 | 71% | 2.11 | 0.298 | 2.04 | 0.97 |

Reading: widening a tight incumbent to fit the budget destroys its concentration (down to 2% of the fee-earning liquidity shrinking would keep); for a wide incumbent the two are equal. Both meet the same loss budget. **Proposal [P]: shrink.** It is exact, one formula, keeps the strategy's shape, and is never worse.

---

## 7. Gap-loss definition: a discrepancy between the spec table, the slice and the prototype [M]

- The spec table (budgets sized from it) is the **loss relative to the full-range twin** in the spec text, as a share of the sleeve's own value.
- The slice's `_gapLoss` computes exactly that (shortfall against the twin).
- The prototype's `CanaryMeter.gapLoss` computes the sleeve's **own hedged loss**, which it calls an upper bound on the loss against the twin.

Own loss versus twin-relative, G = 20%, price range exp(plus or minus w):

| Half-width (log) | Own hedged loss | Twin-relative (slice) | Spec table |
|---|---|---|---|
| 0.002 | 9.96% | 9.49% | 9.5% |
| 0.05 | 8.99% | 8.43% | 8.3% |
| 0.1 | 7.95% | 7.39% | 7.0% |
| 0.2 | 5.79% | 5.24% | 4.3% |
| 0.4 | 3.07% | 2.52% | 2.5% |
| 0.8 | 1.69% | 1.13% | 1.1% |

Reading: the slice matches the spec table closely (within about 1 point; the table's exact range convention for w = 0.2 is not recoverable from the notes). Own loss is a stricter upper bound: the same for tight ranges, up to about 50% higher for wide ranges. Own loss needs no twin, so it is also cheaper and shorter code. **Update 2026-11-25 (see `CANARY_DECISIONS_RESEARCH.md` section 1):** computing the raw shortfall against the reserve showed that the twin-relative definition already upper-bounds what depositors lose against the reserve (equal for centred ranges, larger off-centre), while own loss costs capacity (wide ranges) for no extra protection. **Pick [P]: keep twin-relative.** The earlier lean toward own loss is withdrawn.

---

## 8. Outside facts

**Second price source** [W]. Uniswap v4 has no built-in oracle; oracle behaviour comes from hooks. Options found: OpenZeppelin's `BaseOracleHook` (v4 pool records observations and exposes a TWAP interface, with a v3-style variant), and Uniswap Labs' truncated-oracle hook (a geometric mean with a per-block price movement cap; the 2023 blog says it was still in development). The geomean-oracle hook allows one pool per pair. The v3 `observe()` route (deep v3 pool, average tick over the window, price = 1.0001^avgTick) needs no new deployment. Cautions: observation cardinality on thinly traded v3 pools can silently shorten the effective window [W]; manipulation cost of a 30-minute TWAP is reported at roughly 25% of pool TVL for a 1% deviation (one secondary source) and a single block cannot move it by more than about +100% / -50% (Euler's simulator) [W, secondary]. **Proposal [P]:** deep v3 pool via `observe()` per pair; skip pairs with no deep v3 pool or run them with a wider tolerance. Decide the pool per pair at deployment. [?]

**Chainlink thresholds** [W]. ETH/USD on Ethereum mainnet lists a 0.5% deviation threshold on data.chain.link; the 1-hour heartbeat comes from a secondary source. BTC/USD mainnet parameters were **not confirmed**. Feed listings use 0.25%, 0.5%, 1% and 2% across pairs; a 2026 changelog lowered thresholds on some Arbitrum feeds (not mainnet). Keep the spec's rule: verify on the live feed page before each deployment.

**Routing of dynamic-fee pools** [W]. The intake form says dynamic-fee pools will not route natively, so the "No" answer is the form's own rule. Uniswap's help page says the interface's classic routing "will automatically consider routing through any pool on v2, v3 or v4, including pools with hooks or custom fee tiers", and UniswapX can support hooked pools; a community list describes a per-chain Routing API allowlist of hook addresses (secondary source). So native routing is **unsettled**; the guide's wording was changed to say so. [?]

**Hook address mining** [W]. Uniswap's docs use `HookMiner.find(CREATE2_DEPLOYER, flags, creationCode, constructorArgs)` (v4-periphery utility). The deployer address must match the one used when mining, and the flags must exactly match what the hook's own permissions report, otherwise the pool reverts with `HookAddressNotValid`. **Proposal [P]:** call `Hooks.validateHookPermissions` in the hook constructor so a bad address fails at deployment, not at pool creation.

---

## 9. What this research did not settle

- The real feed's latency, the real second pool's basis, stable-pair feeds, and the WBTC peg (need live data; not researchable offline).
- Whether the scored excess series would behave differently if rebuilt per oracle round (the replays are daily; section 1b is a sensitivity analysis).
- The hook's real liquidity share `s` (section 5 depends on it; it is a product outcome, not a data fact).
- Willingness of curators to run for a fee that pays about zero (not researchable from data).
- `fees_usd_per_day` is read as pool-wide; if it is the replay position's own fees the gate numbers change by the share ratio.
