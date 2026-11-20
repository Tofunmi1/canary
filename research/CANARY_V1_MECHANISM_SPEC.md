# Canary v1 mechanism spec (research-phase design doc)

Date: 2026-11-20. Status: DECISIONS APPROVED 2026-11-20 (user: "go with the best decisions", i.e. my recommendations below). Building has NOT started and still waits for the user's go. Nothing here is built; no contract code was changed to write it. The user said "main building is later", so this document is the contract of intent that building will follow once they say go.

Labels: [M] measured or proved in our own files, [D] derived here from numbers we already have, [P] my proposal, not researched, needs the user's yes or a test, [?] open.

Source of truth for numbers: `research/CANARY_RESEARCH_ROUND2.md` (Rounds 2 to 4), `CANARY_PROOFS.md`, `canary/src/CanaryHook.sol` (checked 2026-11-20), the book `research/canary_paper/Canary_first_principles.pdf`.

Each item below gives: the answer chosen, the alternative rejected and why, the basis, and what stays open.

---

## 1. Post-promotion risk envelope

**Code today [checked]:** `_weight(incumbent)` returns `WAD - Σ candidate weights` (residual). The stress cap (`_candW`) applies only to candidates. A promoted incumbent therefore has no gap-loss cap, no bond coverage rule and no reduce-only path.

**Chosen [P, built from D numbers]:**
1. **The incumbent gets its own stress-capped weight.** `w_inc = min(residual, incBudget / stressLoss_inc(G))`, using the same `gapLoss` meter as candidates, at G = 20%.
2. **The remainder sits in a passive reserve sleeve:** a hook-owned full-range position, zero curator discretion, scored as the full-range twin by construction. The vault is therefore always `candidates + capped incumbent + passive reserve`.
3. **`incBudget` proposed at 2% of pool NAV** (worst-case gap loss relative to the full-range twin). Arithmetic from the Chapter 8 stress table at G = 20%, loss as a share of the sleeve's own NAV [D]:

   | Incumbent range half-width | Stress loss of own NAV | `w_inc` ceiling at 2% budget |
   |---|---|---|
   | 0.002 (very tight) | 9.5% | 21% |
   | 0.05 | 8.3% | 24% |
   | 0.2 | 4.3% | 47% |
   | 0.8 (wide) | 1.1% | 100% (limited by the reserve rule only) |

   A passive full-range incumbent has stress loss 0 relative to the twin, so it keeps 100% and the whole question disappears. The envelope only binds when the incumbent is an active, tight strategy.
4. **Reduce-only emergency path.** A permissionless `deleverageIncumbent()` moves the incumbent's positions toward full range (inventory-preserving, no swap, works off the reference) when any of: stop hit (the same 0.5% rule), mode is Degraded or Frozen (item 5), bond below coverage (item 7), or the stress cap is exceeded after a range change. In-kind exit stays available at all times.
5. **A demoted incumbent** re-enters as a candidate at `w0` (the existing `promote()` already does this) and its bond stays locked for the notice window plus `n` epochs.

**Rejected:** (a) leave the incumbent uncapped, which is today's code. The headline claim "a bad curator can only cost their own small sleeve" is false for the incumbent, and the cheapest attack is to earn promotion once. (b) A fixed 50/50 split between incumbent and reserve. It ignores that range width sets the loss, so it over-protects wide strategies and under-protects tight ones.

**Open:** [?] the 2% budget is a policy number. It is a depositor-risk choice, not a data result; the user should set it or set one per share class. [?] "Loss relative to the twin" excludes the market exposure the depositor chose, so the reserve must be named in the product as passive, not safe.

---

## 2. Capacity rule closure (clip and capital coupling)

**Code today [checked]:** `CanaryMath.betStep(W, e, b, lam, cap)` computes `f = WAD + floor(lam * e / b)` with the unclipped `e`. `_close` passes `e` straight in and has no `c_t`.

**Chosen [M, from Round 4 and `floorcheck.py`]:**

`x~ = max(x, -b)`, `W' = min(M, W * (1 + κ * c * x~))`, `κ = 1/b`, `b = stop = 0.5%`, `M = 50`, `w0 = 1%`.

- **`c_t` definition:** the executed fraction of the allowance, `c = _candW(id) / (w0 * W)` taken from the weight actually in force, **snapshotted at epoch open (and at every sub-epoch open after a stop), not recomputed at close**. The proof needs `c_t` to be known before the epoch.
- **Credit coupling:** the same `c` multiplies the wealth step and defines exposure, so the scored credit and the real capital move together. This is what restores the `-w0/κ` floor (counterexample: 0.1% then 2% exposure gave −0.95 bp against a −0.5 bp floor).
- **Loss beyond the clip:** `max(0, -x - b)` is not scored. It is the gap-loss term, bounded by weight (stress cap), not by statistics.
- **Fee side:** `g` for fees stays unclipped in dollars (it is real money). Only the wealth step is clipped.

**Rejected:** (a) keep the unclipped `betStep`. Round 4 showed gap days (−18% and −4%) break the `1/M` bound without the clip. (b) A clip at `−b` with `c_t` computed at close. This lets exposure be gamed after the fact and voids the supermartingale argument.

**Build implication [D]:** the hook is 16 bytes under the size limit. The change adds a snapshot slot and a multiply per sleeve, so it needs the scoring carve-out into a linked public library (or a separate `CanaryScore` contract). That is an engineering choice, not a research one.

**Open:** [?] sub-epoch (stop-closed) scoring with a per-sub-epoch `c`: the code path exists but the proof sketch only covers the full epoch with fixed `c`. Needs a differential test against `floorcheck.py` before it is called closed.

---

## 3. Fee accounting

**Code today [checked]:** `cumG` and `peakG` in dollars; fee shares minted against `totalShares` at settlement; no per-depositor equalization; no clawback.

**Chosen [P], and it depends on item 4:**
1. **Crystallise every epoch**, not per year. The fee is `φ * max(0, cumG - peakG)` on the management-only excess `g`, minted as shares. Epochs are short, so the dilution error on a mid-epoch depositor is bounded by one epoch of excess (scored excess is clipped at b, so at most `φ * b` of NAV).
2. **Deposit and withdrawal price = (NAV − unminted fee accrual) / shares**, so nobody enters or leaves at a price that ignores fee already earned.
3. **Fee vesting with clawback.** Minted fee shares go into an escrow that vests over `notice + n` epochs. If `cumG` falls back toward the level at which an unvested tranche was charged, that tranche is burned first and the bond second. This is the "streaming clawback" the design promises, now with a mechanism.
4. **No per-depositor series accounting (equalization).**

**Rejected:** (a) per-depositor equalization or series accounts. It costs a storage slot per depositor per sleeve, and the error it removes is bounded to a single epoch, so it fails a cost-benefit test. (b) Clawback from bond only. The bond is sized for leaks (item 7), not for returning fees, so it would be undersized.

**Basis [M]:** luck-fee bound `E[fee before promotion] ≤ φ * (w0 * NAV / κ) * ln M`, about `3.9 * $50 * φ` per $1M of NAV. The fee is small by construction for a no-skill curator.

**Open:** [?] vesting length is a proposal. [?] escrowed shares and in-kind exit: confirm the escrow is burned before or alongside the exit so a curator cannot withdraw unvested shares.

---

## 4. What the curator is paid for

**Data [M, Round 4]:** the hedged "winners" were `+3.97 APR configuration + 0.00 management` at the median. The full rule (`_excess` already uses it) pays management only, and management is about zero in 440 candidate runs (detectable edge is 5 to 9 APR points per window).

**Chosen [P] (this is coupled to the pitch decision A/B, so it is the user's call):**
- **v1 keeps exactly one fee: a high-water-mark fee on management-only excess** (what `_excess` already computes), `φ` default small and tunable per share class.
- **There is no separate "configuration lane" paid to curators.** Configuration (the opening range) is a **declared mandate parameter** that the depositor selects by choosing the share class or deployment (for example "wide static band", "±10% static", "stable band"). It is priced at the vault level as a flat management charge, set at deployment, not earned.
- **The honest expectation is stated in the product:** under pitch B the fee will mostly pay about nothing. Its job is to be unforgeable (no payment for beta or for an opening range), not to be large.

**Rejected:** (a) delete the fee entirely. It is the only thing that gives a curator with a real management edge a reason to show up, and it costs depositors nothing when there is no edge. (b) A configuration lane paid on the old score H. That would pay for hedged returns on strategies that are raw losers (active families −10 to −43 APR raw), and for an opening range whose persistence is the range persisting, not skill (management next window −0.77).

**Open:** [?] whether anyone wants to curate for a fee that pays about zero. Willingness to pay and who funds trials are not researchable from data (stated in `CANARY_RESEARCH_ROUND2.md`).

---

## 5. Oracle topology

**Code today [checked]:** a single `IRefOracle`, `latest()` returning `(sqrtPriceX96, updatedAt)`, rejected when older than `MAX_AGE`. No second source, no mode machine on disagreement.

**Chosen [D from Rounds 2 and 3, thresholds P]:**
- **Primary:** a push feed behind the swappable `IRefOracle` interface. Use BTC/USD for BTC-denominated pools (the cbBTC/USD feed is 2%/24h, so not used). ETH/USD and BTC/USD are 0.5%/1h on mainnet; verify on data.chain.link before deployment because thresholds change.
- **Secondary:** a 30-minute TWAP from an independent deep pool, used only to detect disagreement, never as the reference.
- **Mode machine (as in the book, Chapter 9):**
  - **Normal:** primary fresh and `|primary − TWAP| < τ`.
  - **Degraded:** primary older than `MAX_AGE`, or disagreement above `τ`, or pool deviation beyond `MAX_DEV`. Allowed: exits, de-risking and inventory-preserving actions. Not allowed: new intents, scoring credit, announcing promotion. Swaps continue at the base fee.
  - **Frozen:** Degraded longer than `D`, or the feed reverts. Allowed: exits only, plus the item 1 deleverage. Weights move to the reserve.
- **Data Streams (pull) later**, behind the same interface; unmeasured, so no claim now.

**Rejected:** (a) median of three. For a given pair on mainnet there is usually one first-class feed, and a median across lower-quality sources adds attack surface for little accuracy. (b) Using the pool's own TWAP as the reference. It is exactly the snapshot-manipulation path the book lists under attacks.

**Thresholds, now set [D, replay 2026-11-21, see the results section below]:** `τ = 200 bp` (same as `MAX_DEV` for volatile pools), `D = 1 hour`, `MAX_AGE = 2 hours`. Provisional until the real feed's latency and the real second pool's CEX-to-DEX basis are measured.

**Open:** [?] the thresholds above rest on a structural replay (rebuilt feed against a 30-minute TWAP of Binance closes), not on the real feed or a real pool. [?] **WBTC peg:** WBTC/USDC is valued off BTC/USD, so a WBTC depeg is unmodelled. [?] The Round 4 scores run on the oracle judge; whether the judge understates management versus truth is untested.

---

## 6. Checkpoint payer and cadence

**Code today [checked]:** `afterSwap` can checkpoint inline on the first swap after a new oracle round; `poke()` is the public alternative. Research: inline costs the swapper about 658k gas and finds 31 of 47 winners; a poke 1 to 5 minutes after a round finds 46 of 47 (rank 0.94 to 0.97); 15 minutes finds 36 of 47.

**Chosen [M from Round 2, reward formula P]:**
1. **Production uses `poke()` only. Swaps never checkpoint.** `afterSwap` keeps its cheap reference snapshot work and the dynamic-fee read; nothing that costs the swapper 658k gas.
2. **Cadence:** first poke after each new oracle round, target within about 5 minutes, plus a 6-hour backstop.
3. **Fee-budget gate:** a poke is only paid if fees accrued since the last checkpoint ≥ 10 × the poke's estimated gas cost (gas-adaptive, about $59 at 5 gwei and ETH $1,800), or 6 hours elapsed. The gate never produced a false alarm in the replay.
4. **Payer:** the poker is refunded gas plus a small tip, both **paid from sleeve fee income, not from depositor principal**. If fees do not cover the backstop poke, the shortfall is taken from the passive reserve's fee accrual. A poke that is not paid is not required, so liveness is not a hostage to funding.
5. **Anyone can poke.** The curators have the strongest incentive and will poke their own sleeves.

**Rejected:** (a) keep inline as the default: it costs the swapper, and it is less accurate in the replay. (b) A dependency on a keeper network. It adds a liveness dependency that is not load-bearing.

**Open:** [?] the inline-vs-poke accuracy gap is **not explained** (the inline mark is only 0.3 to 2.7 bp further from the reference). We keep poke because it works. [?] **timing games:** a poker choosing a moment within the 5-minute window, or swapping just before the poke, to move what the positions hold at the checkpoint. The scoring marks at the reference, but this is not threat-modelled; it goes into the P1 threat model.

---

## 7. Bond (settled 2026-11-21: what works, sized where the weight is)

**User direction, clarified:** not "no large bonds" literally; pick what actually works. The evidence says the protection that works is weight (stress cap), the Leash and the stop; collateral sizing has not been measured. So the bond follows the weight:

**Chosen [P]:**
- **Candidates: a small fixed bond** (`MIN_BOND`). Their weight is stress-capped at about 0.5% to 4.5% of the pool, so a large bond adds little and would shut out small curators. It serves as anti-spam and as the second source for a fee clawback.
- **The incumbent: a bond sized to its weight**, `bond >= w_inc x NAV x leak limit x n` (n from the 6-hour backstop), enforced as a condition of `promote()`. This is the only place the weight is large, so it is the only place a sized bond earns its cost. It is not a gate on how fast a candidate's capital ramps.
- **Capacity is not bond-limited.** Wealth, the stress cap and the incumbent budget (item 1) set weight; the bond does not.
- **Fee clawback** comes from the unvested fee escrow first, then the bond.

**Rejected:** (a) bond-limited capacity for candidates: it slows the evidence ramp and excludes small curators for protection the stress cap already gives. (b) a small fixed bond for the incumbent: it would be a token amount against the pool's largest exposure.

**Open:** [?] the leak limit per pool class (tied to `MAX_DEV`) and `n` are unmeasured; the incumbent bond amount follows from them. Until set, treat the formula as the rule and the numbers as placeholders.

---

## 8. Parameter defaults per pool class

Pool classes come from Rounds 1 to 3. `w0 = 1%`, `M = 50`, `κ = 200`, `b = stop = 0.5%`, `G = 20%` and the raw floor `−2% APR` are approved defaults [M, approved on 2026-11-18].

| Parameter | Robust or regime-dependent volatile 0.3% | Volatile 0.01% / 0.05% | Stable pairs |
|---|---|---|---|
| Candidates run | up to 5 per pool | none | none (a static band is a *parameter*) |
| `w0` / `M` / `κ` / `b` / stop | 1% / 50 / 200 / 0.5% / 0.5% | n/a | n/a |
| Stress gap G, budget | 20%, 0.05% of NAV per candidate (0.25% total) [P, from the Chapter 8 suggestion] | n/a | n/a |
| Incumbent budget (item 1) | 2% of NAV [P] | n/a (passive) | n/a (passive band) |
| Raw floor | −2% APR | n/a | n/a |
| Revenue floor (to run candidates at all) | 100 swaps/day and $1,000/day [M, thin-pool test] | not run | not run |
| Reference guard `MAX_DEV`, oracle `τ` / `D` / `MAX_AGE` | 200 bp; 200 bp / 1 h / 2 h | 200 bp; same | 50 bp; not measured |
| Dynamic fee | shadow mode first, bounded (base to cap, α = 0.5) | **the product here** (shadow first) | not proposed |
| Declared mandate | chosen by share class | passive incumbent | static ±0.05% band, deployer-chosen |

Regime-dependent pools (ETH/USDC and ETH/LINK in falling markets, ETH/WBTC in a crash, ETH/DAI in a rally) run the same parameters but the candidate list may be empty. ETH/USDT and ETH/UNI (0.3%) run the safety layer only.

**Rejected:** per-pool tuning of κ, b and M. The sweeps show the knee at b = stop = 0.5%, and tuning per pool multiplies the number of choices without data to support them (multiplicity: false promotions scale with count).

**Open:** [?] the stable class has no earned-capacity story at all, so only the band and the reference guard apply. [?] the 100 swaps/day and $1,000/day floor is validated on a handful of pool-windows only; out-of-sample pairs are a P1 item.

---

## Contract change list (when the user says go)

In order, each with a test:
1. `betStep` with clip and `c_t`, plus a snapshot of `c` at epoch open. Differential test against `floorcheck.py`.
2. Move scoring to a linked library or `CanaryScore` contract (size).
3. Incumbent stress cap, passive reserve sleeve, `deleverageIncumbent()`.
4. Incumbent bond rule enforced at `promote()`; candidates keep a small fixed bond.
5. Mode machine with a secondary TWAP source and `τ`, `D`.
6. Remove inline checkpoint; poke reward and gate.
7. Fee escrow, vesting and clawback; deposit and withdrawal price net of accrual.
8. Per-class parameter presets in deployment scripts.

## How the pasted P1 list maps here

- **Positive control (synthetic curator with a known edge):** run in parallel. The null is credible only if the judge also promotes a known winner. Existing evidence: the Kelly simulations promote at the expected speed; a replay-level injected edge has not been done.
- **Out-of-sample pairs and an ETH/USDC up-market window; revenue-floor validation:** parallel. Feeds item 8.
- **Dynamic fee in or out:** my recommendation is **in, shadow mode first**. Numbers are first-order only (+0.24 to +0.93 pts at α = 0.5, downside about 0.27 pts); it is the one depositor-side gain that needs no winner.
- **Threat model:** donations (the hook already reverts `beforeDonate`), nested swaps, self-swaps, rounding-direction withdrawals, oracle manipulation, bond accounting, and the poke timing game from item 6.
- **Deployment (CREATE2 flags, chain, PoolManager addresses, router simulation):** parallel. Mainnet only for measurements; chain choice stays out of scope unless the user asks.
- **No more research on:** assembly optimisation, more strategy families (the result is "no management edge ≥ 5 APR"), integration logos.

## Decisions (approved 2026-11-20: the recommended option for each)

1. **Pitch A or B** (Chapter 10). It sets item 4. I recommend B.
2. **Incumbent budget** (item 1): 2% of NAV proposed.
3. **Whether the fee pays management only** (item 4): proposed yes, with a configuration declared as a mandate.
4. **Dynamic fee in or out:** proposed in, shadow first.

**Approved choices:** pitch B (bounded trials, honest rejection, safety layer, bounded dynamic fee; no claim that curators earn capital by beating passive); incumbent budget 2% of NAV (per share class adjustable); fee pays management-only excess with configuration as a declared mandate; dynamic fee in, shadow mode first. Items 1 to 8 as written above. The [P] numbers (vesting length, oracle thresholds tau and D, leak limit per pool class) stay proposals until the P1 replays set them.

---

## Replay results, 2026-11-21 (the two research items that set the [P] numbers)

Scripts: `research/lab/real/pools/poscontrol.py` (output `o_poscontrol.txt`) and `oracle_disagree.py` (output `o_oracle_disagree.txt`).

### A. Positive control: does the promotion rule promote a real edge?

**Design.** Noise is the real per-epoch excess series of all 440 candidate runs above the revenue floor, mean removed, resampled in 5-epoch circular blocks (real skew and tails kept). A known edge of annual information ratio IR is added to each, and the hook's clipped rule (`b = 0.5%`, `κ = 200`, `M = 50`, `c = 1`) runs on it. Median daily sigma is 0.18% and the median worst epoch is −0.68%, which is beyond the clip.

**Results [D].**

| True IR | Promoted within 181 days | Promoted within 365 days | Theory days to M=50 |
|---|---|---|---|
| 0 (null, mean of raw series removed) | 5.3% | 6.2% | never |
| 1 | 8.7% | 9.3% | 2,856 |
| 3 | 19.8% | 24.3% | 317 |
| 5 | 34.8% | 42.9% | 114 |
| 10 | 72.8% | 79.3% | 29 |

Same test with the null the guarantee is actually about (the *clipped* score re-centred to mean zero), 181 days:

| Group (by series daily sigma) | IR 0 | IR 1 | IR 3 | IR 5 | IR 10 |
|---|---|---|---|---|---|
| all | **0.8%** | 6.9% | 23.9% | 54.2% | 86.9% |
| low sigma (≤ 0.12%) | 0.2% | 1.1% | 9.4% | 26.6% | 61.2% |
| mid sigma | 1.4% | 5.3% | 26.2% | 59.1% | 99.6% |
| high sigma (> 0.23%) | 0.8% | 13.7% | 39.0% | 77.7% | 100.0% |

**What this shows.**
1. **The control passes.** Under the guarantee's own null, the false-promotion rate is 0.8%, below the `1/M = 2%` bound. A strategy with a known edge is promoted, and the rate climbs with IR.
2. **It is slow and partial, matching the earlier real replay.** An IR-3 curator promotes within a half-year only about 1 time in 4 to 5 (24% here; the real replay had 31 of 125 true winners, 25%). Reliable promotion in half a year needs IR of about 10. The slow-trust statement stands.
3. **The clip's price is real and now measured.** If the raw series has mean zero but takes losses beyond `b`, the clipped mean is above zero and 5.3% of no-skill series promote, 2.6 times the bound. The guarantee does not cover that case. Weight caps and the stress budget are the only protection against a strategy that sells gap risk.
4. **`κ = 200` fits mid-volatility series only.** The Kelly-optimal bet at IR 3 is 570, 86 and 58 for the low, mid and high sigma groups. Low-sigma (wide-range) strategies are underbet, so they promote slowest; high-sigma ones are overbet. A per-class `κ` is possible but the data does not support tuning it now; it stays 200.
5. **Not tested:** the oracle-judge F series (the summaries do not store it; this uses the endpoint judge's per-epoch excess), and an edge injected into *truth* and read through the judge, which would also show the judge's resolution loss. The positive control therefore checks the rule on realistic noise, not the full pipeline.

### B. Oracle disagreement: how far apart are the feed and a 30-minute TWAP with no attack?

**Design.** A 0.5% / 1 h push feed rebuilt from Binance 1-minute closes (ETHUSDT, BTCUSDT), against a 30-minute geometric TWAP of the same closes, over the three windows. This is the structural gap with nobody manipulating anything. Real feed latency and the real second pool's basis are not in it.

**Results [D]** (gap in basis points; episodes are runs of consecutive minutes above the threshold):

| Pair, window | median | p99 | p99.9 | max | Time above 200 bp | Longest episode above 200 bp |
|---|---|---|---|---|---|---|
| ETH, rising | 12.3 | 96 | 199 | 878 | 0.10% | 22 min |
| ETH, crash | 11.9 | 110 | 211 | 549 | 0.13% | 18 min |
| ETH, falling | 9.1 | 81 | 175 | 592 | 0.06% | 22 min |
| BTC, rising | 6.9 | 46 | 95 | 838 | 0.01% | 17 min |
| BTC, crash | 9.1 | 75 | 141 | 351 | 0.02% | 13 min |
| BTC, falling | 7.1 | 57 | 115 | 363 | 0.01% | 9 min |

Lower thresholds flap: at 50 bp ETH is above threshold 3 to 6.5% of the time, at 100 bp 0.6 to 1.3% (episodes up to 40 min). The rebuilt feed's age never exceeded 59 minutes, as the heartbeat guarantees.

**Chosen from this [P resting on D]:** `τ = 200 bp`, which flags the structural gap only 0.01 to 0.13% of the time with episodes under 25 minutes. `D = 1 hour` is more than double the longest structural episode (22 min at 200 bp), so a Frozen state means something other than a fast market. `MAX_AGE = 2 hours` is twice the heartbeat, which leaves room for real latency.

**Not covered:** stable pairs (different feeds; `MAX_DEV` stays 50 bp and no `τ` is proposed); the real CEX-to-DEX basis of the second pool (add it on top of `τ`, then re-check); real Chainlink latency; the WBTC peg.

### What this changes in the spec
- Item 5: thresholds are set, still provisional against the two unmeasured items above.
- Item 8: `κ` per class stays 200; no per-class tuning.
- The pitch language for B should say "promotion needs a large, persistent edge: IR 3 promotes about a quarter of the time in half a year".

---

## Two speeds (added 2026-11-21, answering "can promotion be fast?")

Measured in `fasttiers.py` / `o_fasttiers.txt` on real noise, clipped null. Honest result: **incumbent promotion cannot be days.** Full promotion within 14 days needs a true IR of about 20 (49% of runs), and lowering the bar rewards luck: with no skill, 14% of runs reach 2x wealth within a week.

**The system that makes sense [P]:**
1. **Fast: capital follows evidence continuously.** A candidate's weight is `w0 x W` (then capped by the stress budget), so a strong edge gets more capital within weeks, no gate and no vote. IR 10 reaches 5x wealth within 14 days about half the time (no-skill: 4%). The dollars at risk are bounded by the stress cap, not by the evidence.
2. **Slow: becoming the incumbent keeps the 50x bar** (clipped null, `1/M = 2%` false promotion). It is a certification, announced with a notice window. It is the rare outcome, and the pitch says so.
3. **No collateral gating of the ramp and no vote** at either speed. A sized bond applies only to the incumbent, at promotion.

**Caveat on "fast capital":** the stress budget (proposed 0.05% of NAV per candidate, 0.25% total) limits actual weight to about 0.5% for a tight range and about 4.5% for a wide one. So the ramp is fast in wealth terms, but real dollars are small until promotion; that is the deliberate cost of safety, and it is why the ramp can be fast at all.
