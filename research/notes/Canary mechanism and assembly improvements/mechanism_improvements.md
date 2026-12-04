# Canary mechanism improvements

**As of 2026-11-19 · Research handoff, not an accepted decision.** Labels: **[S]** inspected source fact; **[R]** reported simulation, not rerun; **[D]** checked deduction; **[P]** proposal; **[U]** unknown. Earlier “locked/decided” labels authorize no new policy. Implementation, security and gas experiments remain adjacent workstreams.

## 1. What should an unhedged depositor buy, and what should the curator be paid for?

### Takeaway

**[P] Recommend a small passive-first, unhedged mandate with one explicitly funded challenger—not promised active alpha.** Separate delivered outcomes, management attribution and executed hedging; compensate only aggregate, flow-adjusted net surplus. Replacing full-max authority with an investable primary benchmark is a **proposed policy change**; test both policies.

### Cited Findings

- **[R] Round 4 supersedes the old winner story:** among 440 screened runs, ordinary daily `t≥2` yields 81 old hedged/full-range winners, **1 full-comparator winner**, 19 own-control management winners, 1 raw/full-range winner and 0 raw/static-±50% winners. Full rule plus the raw gate gives **zero promotions**. The full-rule winner has reported **−21.9% APR raw excess versus full-range**, not necessarily an absolute loss. These are descriptive classifications, not prospective or dependence-adjusted proofs. [`research/CANARY_RESEARCH_ROUND2.md:220–242,267–272`][round4]
- **[R] Reported medians are +3.93% old hedged excess, +3.97 configuration and 0.00 management.** One-window detectability is roughly 5–9 APR points for active-family management and 18–21 for raw excess; undetected smaller/different edges remain possible. [`research/CANARY_RESEARCH_ROUND2.md:239–243`][round4]
- **[S] LVR separates exposure P&L from fees minus adverse selection in its model; §5.2 does not prescribe market-neutral investment, and §7.4 distinguishes frictionless attribution from trading/short-margin costs.** Same-pool holdings need not have matching delta. [LVR, Theorem 1/Eq.13, §§5.2/7.4][lvr]
- **[S] Derive documents benchmark-denominated HWM fees, dilutive share mints and settlement before deposit/withdrawal math.** ERC-4626 standardizes a single-underlying-asset interface, not Canary's benchmark, allocation or two-token exit economics. [Derive fees][derive]; [ERC-4626, Abstract/Rationale][erc]

### Inferences

#### Ranked proposal 1 — Mandate-aligned opportunity account and aggregate fee gate

**Problem:** synthetic winners can underperform for ordinary LPs; sleeve fees can coexist with portfolio losses. **Design:** offer the contract below; retain full-max as a labeled strict-skill policy/diagnostic. **Assumptions:** a prospective feasible passive alternative, comparable funding/flows, causal marks and attributable costs. **Cost:** weaker raw power, cohort accounting, potentially no promotions/pay. **Failure mode:** weak/posthoc baselines, exposure mismatch, subsidized signals or premature crystallization manufacture success. **Precedent:** LVR attribution, Derive's HWM and ERC-4626's asset/share distinction—not new fee inventions. **Plausible distinctiveness:** enforceable pooled opportunity-cost accounting tied to funded v4 trials. **Go/no-go:** reconcile fee/flow cases and beat both §3 controls; otherwise retain unpaid passive configuration or explicitly priced accountability. [LVR][lvr]; [Derive][derive]; [verification log][checks]

| Lane | Authority/pay objective | Necessary limitation |
|---|---|---|
| **Raw-outcome allocation — provisional default** | Net unhedged outperformance of a frozen investable mandate; incumbent comparison informs replacement. | Includes configuration, exposure and risk premia. Call it mandate value, not direction-independent management skill. |
| **Strict management-skill** | Preserve `h_candidate − max(h_incumbent,h_full-range,h_frozen-own)` with frozen attribution controls. | Exact own-range replication scores ≤0 before manager costs, not necessarily zero. Synthetic success needs a net raw/risk gate before ordinary depositor pay. |
| **Actually executed hedge — defer** | LP, hedge, margin and cash form one funded NAV and a matched passive-plus-hedge control. | Choose passive-exposure matching or market neutrality explicitly; include fills, signed funding, borrow, basis, collateral yield, liquidation and closeout. Delta subtraction is not a hedge. |

Full-max is a hindsight control envelope, not one prechosen investable portfolio. The recommended **economic contract**, not new code: one pool/deployment mandate; a depositor-selected passive incumbent; initially at most one live challenger; no leverage, external shorting or extra yield modules. Range configuration is declared upfront without a dynamic-skill fee. Ordinary holders consent to a stated discovery spend/loss ceiling—or sponsor/curator capital bears discovery instead. Promotion permits bounded authority/capital growth, not automatic full allocation. Existing holdings remain under incumbent dollar/percentage, inventory, joint raw-stress and growth limits. Exit returns recoverable proportional inventory, not insured numeraire value. [Prior report:24–38,129–141][concept]

**Freeze admission before observation:** candidate/version and permitted adaptation; complete entry position vector and idle assets; control entry time/notional, finite tick bounds, top-up/redeem rules and collection/compounding; incumbent common evaluation origin; benchmark policy; oracle/token identity and causality; observation/stop schedule; costs/payers; stakes, gates, notice, caps and attempt budget. Material changes are prospective new hypotheses, not permission to erase fee or loss history. Broad **technical compatibility** is separate from supported valuation/reward semantics, adequate evidence, available funding and launch priority. Thin pools may be supported but “insufficient evidence/unfunded”; one historical revenue floor is not an asset whitelist or universal break-even rule. [Prior report:30–38][concept]; [meter note:141–144][meter]

**[D/P] Aggregate fee accounting.** For a homogeneous fee series let `A⁻` be assets net of all attributed trading, discovery, keeper, platform and prior compensation costs; `S>0` shares; `p⁻=A⁻/S`; `B(t)>0` the continuous passive value per original share; `H_R` the post-fee relative HWM. External grants/restitution are identified flows, not earned returns. Define:

```text
P_relative = S B(t) [p⁻/B(t) − H_R]⁺
F = φ P_relative, 0≤φ<1;  ΔS = F S/(A⁻−F), for 0≤F<A⁻
p⁺ = A⁻/(S+ΔS);  H_R,new = max(H_R,p⁺/B(t)).
```

For consumer v1, **propose additionally** `F=φ min(P_relative,P_absolute)`, where `P_absolute=S[p⁻−H_A]⁺`; `H_A` is the series' declared-numeraire absolute-recovery HWM, updated as `H_A,new=max(H_A,p⁺)`. Unpaid highs still ratchet; no catch-up. This withholds pay for losing less: $800k versus $750k from $1M permits a $10k relative-only fee at 20%, but zero with absolute recovery. Disclose the tradeoff; not every relative mandate wants it. At $1.1M assets, 1M shares and passive price 1.05, the relative-only fee is $10k, exactly `1,000,000/109` fee shares. [Derive precedent][derive]; [independent arithmetic][checks]

Settle marks/costs/fees **before flows**; use entry series or tested equalization. Late entrants neither pay for pre-entry gains nor inherit prior cohorts' fee-recovery deficits. Fund passive cohorts with the same entry wallet value; mirror contributions and fractional redemptions, charging each arm's conversion/exit costs. Fee-share issuance is not benchmark capital. Internal reallocations, succession and retries cannot erase the external benchmark/drawdown. All curator/platform/sponsor performance payouts share the **aggregate** budget; contributions only split it. A +$100k sleeve, −$120k sleeve and $5k common cost permit no performance fee, not $20k to the winner. Vesting/clawback recovers only collectible specified compensation. [Prior economics:227–258][economics]; [checks][checks]

**Manipulation resistance:** donations, affiliate grants and compensation transfers are not trading surplus; reimbursements cannot erase fee-recovery deficits. Disclose rebates/affiliated liquidity and the sponsor/curator's cost of manufacturing fees. Core warns donations inflate fee growth; blocking them does not prevent subsidized swaps or favorable observation timing. Own-range controls cancel matched exposures, not arbitrary range changes. No discovery bonus for volume or evidence crossing alone. [v4 warning][state]; [`CanaryHook.sol:155–196`][hook]; [Prior economics:172–176][economics]

### Gaps

**[U]** No target depositor, acceptable absolute-versus-relative compensation policy, credible active edge, executed hedge or paying demand is established. Present results justify honest refusal to promote, not a universal no-alpha theorem. A paid static-allocation lane would explicitly change the service currently described as dynamic skill only. [`research/CANARY_RESEARCH_ROUND2.md:259–272`][round4]

## 2. Which accounting and statistical mechanism survives real allocations and changing NAV?

### Takeaway

**[P] Default to decoupled evidence and economic budgets; offer the Round 4 coupled rule only with its exact convention.** Its repaired floor is useful fixed-notional **scored** accounting, not absolute investor protection. Lower clipping changes the null; neither bootstrap calibration nor stopping establishes the needed live conditional assumptions.

### Cited Findings

- **[R] Round 4 reports a predictable executed-fraction repair, 20,000 accounting paths without violations and 0.0054 crossings in 40,000 null paths.** These scripts were inspected, not rerun. [`research/CANARY_RESEARCH_ROUND2.md:245–257`][round4]
- **[S/local] `_close()` credits unclipped, uncoupled excess; `_candW()` separately applies stress capacity; fees accumulate sleeve scored gains.** Reference-priced `_nav()` models post-arbitrage holdings, not immediate exit proceeds. These are economic-model distinctions, not another audit. [`canary/src/CanaryHook.sol:343–361,402–435`][hook]; [`CanaryMath.sol:31–36,73–93`][math]
- **[S] SAVI requires admissible conditional factors/predictable betting, and warns against selecting the best betting strategy after seeing results.** Morpho V2 separates allocator authority from absolute/relative cap checks at allocation; those checks are not continuous liquidation. [SAVI §§2.2–2.5,5.3,6.4][savi]; [Morpho:534–574][morpho]

### Inferences

#### Ranked proposal 2 — Conserved ledgers with separately earned eligibility and capacity

**Problem:** evidence, an allowance, deployed inventory and a spending balance are conflated. **Design:** separate the following accounts and retain them through succession. **Assumptions:** complete claims/liability attribution, actual fills, accepted marks and precommitted observation boundaries. **Cost:** more bookkeeping; decoupling relinquishes the tiny automatic floor claim; coupling slows evidence when exposure is constrained. **Failure mode:** retrospective cap ratios, changing notionals, unrecorded tail/cost losses or resets destroy the intended link. **Precedent:** SAVI's dimensionless evidence and Morpho's allocation caps, with v4 position accounting. **Plausible distinctiveness:** reconstructible evidence-to-funded-execution transitions and conserved aggregate obligations—not caps or martingales individually. **Go/no-go:** exact accounting cases pass, then full state reconstruction and intended-AUM tests pass; no investor-floor marketing before its particular theorem is justified. [SAVI][savi]; [Morpho][morpho]; [v4 fees][position]; [checks][checks]

| Account | Quantity and enforceable rule |
|---|---|
| **Evidence** | Dimensionless `W`, hypothesis/version, accepted score, stake, control and observation status. It is neither assets nor an executable payment. |
| **Authorized capital** | Dollar/percentage allowance `K_i`, constrained by marginal economics, cash and joint risk; `W` can confer eligibility without compelling allocation. |
| **Funded inventory** | Actual LP holdings, uncollected fee claims, sleeve/vault idle tokens and liabilities; distinguish authorized `K_i` from actually executed `Q_i`. |
| **Operations spending** | Cash reserve `R` and cumulative billed burn; annual/lifetime spending authorization separate from principal and collateral. |
| **Loss/risk budgets** | Realized discovery loss, repeated-attempt lifetime loss allowance, joint scenario exposure and continuing incumbent limits; a scenario budget is not an almost-sure loss bound. |
| **Statistical error** | Preassigned attempt budgets `α_j`, with `Σα_j≤α_total`; include versions, pools, affiliates and retries. |

**Conservation:** gross custodied assets equal marked LP principal + uncollected fees + idle tokens + redeemable claims; shareholder NAV deducts bonds, unassigned sponsor escrow and genuine payables. Collection moves claims to cash—never count both. `R` earmarks existing cash, not extra NAV; bonds cannot fund keepers. Each sleeve satisfies `A_i,end=A_i,start+in−out+investment_P&L−costs`; common costs reconcile once. Per reserve currency, `R_end=R_start+earmarked cash receipts+deposits−payments−refunds`, recording conversion inputs/outputs. Noncash fee-growth estimates cannot satisfy this identity. [v4 position fees][position]; [meter I2/I4:99–128][meter]

**Minimal transitions:** `registered→funded/live` requires committed controls, error allocation, principal and operations runway. Close/mark the segment before changing exposure or external flows; record actual executed inventory and the **next** predictable stake. Valid observations may produce `evidence-eligible→noticed→graduated`, but graduation requires cash, capacity and continuing risk approval. Staleness/depleted reserve/disputed measurement blocks new evidence, contested fees and increases; preserve feasible reduction/in-kind exit. Catch-up must account the whole gap or invalidate the attempt under predeclared rules, not drop unfavorable intervals. `frozen→unwound→archived` preserves costs, losses, fees and consumed attempt budget. [Meter I2/I4][meter]

**[D] What coupling really proves.** Fix `a=N₀w₀`, constant `κ=λ/b`, `0<λ≤1`, `W₀=1`, `c_t∈[0,1]` fixed before the interval and actual scored exposure `q_t=a c_t W_(t−1)`. Let `z_t=max(x_t,−b)`, `o_t=(−x_t−b)⁺` and:

```text
U_t = W_(t−1)(1+κ c_t z_t); W_t=min(M,U_t); C_t=(U_t−M)⁺
Σ q_t x_t = (a/κ)(W_T−1+ΣC_t) − Σq_t o_t
           ≥ −a/κ − Σq_t o_t.
```

The upper cap discards positive evidence surplus `C_t`, not economic gains. Independent rational checks pass **4,374** fixed-notional cases. At $1M, `w₀=1%`, `κ=200`, scores +0.5%, −0.5% and `c=(0.1,1)`, uncoupled exposure loses $95; coupled exposure loses $50. A −10% score loses $1,000 including $950 overshoot; the evidence clip pays nothing back. [Round 4 convention][round4]; [checks][checks]

If exposure instead scales with current `N_(t−1)`, set `β_t=N_(t−1)w₀/κ`. The exact identity gains scale terms:

```text
Σq_t x_t = β_T W_T−β_1−Σ_(t<T)(β_(t+1)−β_t)W_t
           +Σβ_t C_t−Σq_t o_t.
```

Doubling notional to $2M before the second loss produces **−$105**, not −$50. Flows, varying κ, changing allocation within an interval and restarting wealth need their own bookkeeping/proof. An endpoint stress-cap ratio is not the precommitted executed `c_t`. Costs after a stop, delayed inclusion, gaps and raw directional losses must remain in real NAV even if absent from `x_t`. A modeled hedged loss is not raw investor loss. **Prefer decoupled actual budgets in v1; preserve coupled accounting only in fixed-notional trial segments with matched score/exposure and retained tail/cap terms.** [checks][checks]; [Prior guarantees:273–387][guarantees]

**Statistical conditions, not marketing:** an integrable adapted score `y_t` must satisfy `E[y_t|F_(t−1)]≤0` under the stated null. Stakes must be finite, nonnegative and predictable, and linear factors already nonnegative. For the uncoupled factor, the boundary is **`1/κ=b/λ`**, not generally `b`; coupled positive `c` moves it to `1/(κc)`. Clipping at −b ensures factor nonnegativity for `λc≤1`, but tests the **clipped-score conditional null**, not raw no-edge. A fixed upper wealth cap cannot increase a valid process; Ville then bounds one threshold crossing by `1/M`. No independence/normality is needed *under those conditions*, but long-run mean zero is insufficient. [SAVI §§2.2–2.5/5.3][savi]; [checks][checks]

**[D] Calibration limitations:** `fwer.py` clips, centers, then floors factors. Values {−b,+3b} become {−2b,+2b}: expected floored factor **1.5**; reclipping leaves positive mean. `floorcheck.py` subtracts positive whole-path means, then reclips in `run()`; this is not live conditional-null construction. A separate **two-sided-centering toy**, not that script's exact law, yields expected wealth **1.25** under a predictable second bet. Neither validates the needed conditions or independently reproduces reported rates. A raw-mean-zero pennies/gap toy has clipped expected factor 1.0989 and ~95.9% uninterrupted crossing probability at M=50. Tail normalization requires a justified **predictable conditional overshoot allowance**; same-path estimation supplies none. [`fwer.py:20–23,38–47`][fwer]; [`floorcheck.py:12–18,37–44`][floor]; [checks][checks]

Precommit mixtures/bet selection rather than maximize retrospective wealth. Across five valid M=50 attempts the union bound is 10%; a 1% total budget needs equal thresholds 500, not 50. Multiplying a 1% capital seed by 500 would imply 5× NAV—another reason to separate capital. Seven qualifying epochs restrict the crossing event, not make its probability `(1/M)^7`. Successful pre-promotion behavior cannot certify future honesty. [SAVI §6.4][savi]; [Prior guarantees:220–256][guarantees]; [checks][checks]

### Gaps

**[U]** No live conditional-null/tail allowance, full flow/cost-aware investor-floor proof or post-promotion insurance has been established. The new arithmetic validates identities/counterexamples under specified conventions only; neither it nor a conserved storage sum establishes physical loss containment.

## 3. Which funded experiments could make the mechanism economically worth building?

### Takeaway

**[P] Proposal 3 is prepaid discovery/observation with capacity options, not an evidence-crossing bounty.** Obtain commitments for useful rejection without winners; prospectively test exact policy, investor wealth and intended scale. No interviews or historical replay occurred here.

### Cited Findings

- **[R] The old checkpoint model uses $5.92 at 658k gas, 5 gwei and ETH $1,800, with a $59 pool-fee trigger and a timeout.** This is not today's quote or collectible vault revenue. [`research/CANARY_RESEARCH_ROUND2.md:61–96`][round4]
- **[S] Actual v4 position fees use existing liquidity times inside-growth change; swap fee growth divides net LP fees by active liquidity.** `TW_L` virtual marginal arithmetic is neither funded inventory nor cash. [v4 `Position:76–101`][position]; [`Pool:384–405`][pool]; [`CanaryHook.sol:436–457`][hook]

### Inferences

#### Ranked proposal 3 — Sponsored discovery with prepaid liveness and measured capacity

**Problem:** early trials underpay, rejection costs money, and pool revenue is not the vault's budget. **Design:** a sponsor/curator or consenting exploration class funds principal, a separate bond and operations runway; a bounded paid observer delivers frozen measurement. **Assumptions:** a willing payer, collectible reserve, executable work and credible deployment capacity. **Cost:** subsidies, delay, wealthy-curator selection. **Failure mode:** depleted cash, invented flow/AUM, wash signals or surprise late-entrant debt. **Precedent:** v4 funded claims, Morpho caps and Derive compensation/stake mechanics. **Plausible distinctiveness:** priced, reconstructible rejection plus conditional capacity—not fiat “self-financing.” **Go/no-go:** accepted prepaid terms and all-in capacity economics; stop expansion if nobody funds rejection and active value also fails. [v4 fees][position]; [Morpho][morpho]; [Derive][derive]

Specify principal ownership/redemption, maximum concurrent/repeated attempts, operating invoices/tip caps, runway, shutdown reserve, spend/loss ceilings and unused-fund refunds. Sponsor **expense advances** may be nonrecourse, repayable only from future aggregate fee surplus; all repayment plus curator/protocol fees stay within `F`. Sponsor-paid invoices enter economic costs once, even without shareholder cash movement; repayment splits `F`, not a second expense. Record advances/repayments/write-offs; no guaranteed AUM or lien on unaware passive/late entrants. Sponsor **loss reimbursement** is separate: covered events, beneficiary cohorts after exit, deadline, liquid haircutted collateral and maximum remaining payout. Neither reimbursement nor the e-process is alpha. Publish outcomes with/without grants, reimbursements and clawbacks. [Prior economics:248–294][economics]

Keeper reserves credit received payment tokens or sponsor deposits—not uncollected/virtual fees or bonds. Prepay scheduled observations, capped actions and closeout; assign common costs once. Freeze cadence, permissible delay, progress nonce, missed-data treatment and payer; no tip for repeating the same observation. Reserve depletion freezes increases/disputed evidence, not history or feasible exit. Moving observations off swaps changes the payer, not total economic cost; defer dynamic-fee policy as a separate causal experiment. [Meter I2/I4:99–128][meter]

**[D] Financing illustration, not demand:** $1M NAV × 0.4% trial × optimistic **eligible** 4% annual excess × 20% take yields **$32/year before expenses**. Round 4's ~4% configuration residual is not proven eligible v1 income. At 20 checkpoints/day, the old $5.92 assumption costs **$21,312 over 180 days**; $1,000/day whole-pool fees at 1% vault ownership give only $10/day versus $118.40/day observations. A $12k annual operator expense at hypothetical 4% eligible edge and 20% take needs $1.5M deployed capital before other costs—not promised future AUM. [Round 3:203; Round 4:239–242][round4]; [checks][checks]

#### Proposed experimental contract and stopping decisions

1. **Exact-policy conformity first.** Register versions, stakes/clips/coupling, capital normalization, raw gates, qualifying epochs, stops, notice, flow/fee rules and exclusions. Test the existing `max(incumbent,full-range,frozen-own)` rule **and** the proposed investable-primary/raw policy as distinct arms. A verified discrepancy needs explicit treatment: the hook maximizes **accumulated sub-epoch** controls; Round 4's judge sums **checkpoint-wise** maxima. A two-checkpoint example scores +0.5% versus −0.5%. Preserve both definitions, test exact hook interval semantics and the reported stricter diagnostic, and include a non-full incumbent; do not silently relabel one as the other. [`CanaryHook.sol:335–340,465–478`][hook]; [`judge.py:392–397`][judge]; [checks][checks]
2. **Untouched/prospective holdout.** Treat inspected/tuned windows as exploration. Propose 180 days discovery plus a separately funded 180-day deployment evaluation, extending or declaring inconclusive when precision fails. Carry inventory, flows, fees, HWM and reserves continuously, include all losers/retries/no-winner pools, and span independently selected regimes. Preassign family error and economic decision horizons; no final-week annualized promotion claim. [Prior economics:355–404][economics]
3. **Three matched-capital arms:** feasible passive without Canary overhead; **Canary-no-trials**; **full Canary** including losers, allocation competition, succession and pay. Match investor **and sponsor** capital/flows, onboarding/conversion/collection/compounding, idle reserves, oracle/keeper/meter/platform costs, slippage, fee dilution and exit. Report compounded flow-unitized net relative NAV, cohort wealth/distributions, drawdowns, burn and subsidy-stripped results; separate shareholder outcomes from total-resource economics. Synthetic attribution/marginal twins remain separate series. [Prior economics:366–404][economics]
4. **Capacity and adverse states:** stage realistic trial AUM through 1×/5×/20× to intended incumbent size. Measure marginal net benefit, fee dilution, routing/competition, new-pool flow acquisition and execution impact; do not call fixed-path twins a finite-capital counterfactual. With competing liquidity 19× trial, fixed-flow per-capital fee yield is only 20/39 of trial at 20× and 20/119 at 100×—illustrations, not forecasts. Jointly test gaps, stale/asynchronous oracles, wrappers/depegs, disputed marks, missed keepers, depleted reserves/bonds, post-stop costs and a behavior-changing promoted manager. Caps persist after promotion; random/time-block designs must account for shared-pool interference and carryover. [Pool denominator][pool]; [checks][checks]; [Prior report:185–189][concept]
5. **Preregister go/no-go:** require economically material positive benefit versus **both** controls with a defensible dependence/family-adjusted one-sided 95% lower bound; positive marginal value at approved AUM; reconciled above/below-HWM entry, exit and succession cases; funded runway and continuing risk limits. Sensitize doubled observed execution/operating cost and justified adverse basis/funding. Same-data bootstrap is sensitivity, not live anytime-null validation. Negative net value rejects active-return claims; low power is inconclusive. Paid rejection needs explicit buyer terms, not substituted alpha. [Prior economics:390–408][economics]

**Funded customer discovery:** propose 8 LP/capital-owner discussions, 4 curator quotes and 2 deployer/keeper offers—convenience samples, not market-size evidence. Show hedged success/raw benchmark shortfall and a zero-promotion six-month invoice. Ask what exposure/passive alternative they buy, allowable losses/exits/fees, willingness to pay for rejection, trial duration/bond, sustainable AUM, and who supplies principal, gas and new-pool flow. Continue only after independent capital owners accept capped terms, a curator accepts a priced deliverable, and a sponsor/deployer prepays liveness. No interviews, quotations, funds or commitments were obtained. [Prior report:181–197][concept]

### Gaps

**[U]** Sustainable willingness to pay, repeatable net alpha, genuine venue/keeper quotes and intended-scale capacity remain unmeasured. The deployment experiment is proposed only; no market replay, Forge work or financing action occurred here.

#### Focused primary-source register

All accessed **2026-11-19**; pins are reviewed revisions, not deployment verification. Six families: **LVR** [v6][lvr], posted 2026-08-20, manuscript dated 2026-05-03; **SAVI** [v2][savi], 2023-06-17; **Uniswap v4** [Position][position], [StateLibrary][state], [Pool][pool], commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6`, 2026-10-23; **ERC-4626** [Final standard][erc], created 2021-12-22, reviewed commit `cf8bff877b00d56cec0c60007a25bae0937d0d03`, 2024-09-25; **Derive** [Fees][derive], undated/unversioned documentation; **Morpho V2** [VaultV2][morpho], commit `2492b8d386257558ae7c4a7f47b7665a86474542`, 2026-11-18. Version histories, revision APIs, exact inspected passages and fingerprints are in the [verification log][checks].

#### Handoff and preservation

**Findings:** passive-first unhedged discovery is the restrained proposal; aggregate net pay/funded capacity need separate ledgers; scored coupling is not insurance or live-null validation; exact max timing differs; demand/capacity are next gates. **Reused:** protected mathematics (19 independent comparisons), prior report/economics/guarantees/prior-art and meter I2/I4; no writing entry point or adjacent experiments rerun. **New files only:** this note, `mechanism_verification.py`, `mechanism_verification_log.md`. **Limits:** arithmetic/enumeration and source inspection, not market/contract/customer validation. **Preservation:** this workstream edited no existing files. Protected partials, 12 Canary sources, four prior notes, Round 4, IDEA and prior report match initial fingerprints. The shared active-folder tree changed in adjacent verification outputs; whole-folder byte preservation cannot be certified. No installs, commits or deployments were performed. [Verification/preservation log][checks]

[lvr]: https://arxiv.org/html/2208.06046v6
[savi]: https://arxiv.org/html/2210.01948v2
[derive]: https://docs.derive.xyz/vaults/fees.md
[erc]: https://github.com/ethereum/ERCs/blob/cf8bff877b00d56cec0c60007a25bae0937d0d03/ERCS/erc-4626.md
[position]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Position.sol#L76-L101
[state]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/StateLibrary.sol#L147-L155
[pool]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol#L384-L405
[morpho]: https://github.com/morpho-org/vault-v2/blob/2492b8d386257558ae7c4a7f47b7665a86474542/src/VaultV2.sol#L534-L574
[round4]: ../../CANARY_RESEARCH_ROUND2.md
[concept]: ../../reports/Canary%20concept%20validation%20and%20improvements.md
[economics]: ../Canary%20concept%20validation%20and%20improvements/economics_and_benchmarks.md
[guarantees]: ../Canary%20concept%20validation%20and%20improvements/guarantees_risk_and_oracles.md
[meter]: meter_and_architecture_innovations.md
[hook]: ../../../canary/src/CanaryHook.sol
[math]: ../../../canary/src/CanaryMath.sol
[judge]: ../../lab/real/pools/judge.py
[fwer]: ../../lab/real/pools/fwer.py
[floor]: ../../lab/real/pools/floorcheck.py
[checks]: mechanism_verification_log.md
