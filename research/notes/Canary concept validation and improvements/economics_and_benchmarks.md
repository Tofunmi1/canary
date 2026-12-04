# Canary economics and benchmark validation

**Assessment date: 2026-11-19. Scope: economic concept validation, not implementation readiness or a security audit.**

## 1. Bottom line

Canary has a useful accountability idea: make the passive opportunity cost visible, limit spending on unproven managers, and avoid paying an incentive fee merely for a market rally. The available evidence does **not** yet validate the stronger product claim that its selection and fee rules produce better net outcomes for depositors.

The decisive distinctions are:

1. **A scientific skill score is not a delivered investment return.** Removing delta exposure helps identify market-making economics. It does not hedge a depositor's assets. The replay's positive results are full-range-relative, synthetically delta-adjusted results, with some LP execution costs—not returns of a funded, executed hedge-inclusive vault.
2. **The tested hurdle is weaker than the concept's hurdle.** The concept requires beating `max(incumbent, full-range twin, own-entry-range twin)`. The reviewed `judge.py`, `pipeline.py`, and `persist.py` use the full-range twin alone. Consequently, their winner counts do not validate the full rule, even if the intended incumbent is full-range.
3. **Static range selection can benefit a customer without being dynamic management skill.** An exactly replicated static candidate cannot beat its identical own-range twin. Promoting pure static bands therefore requires a different configuration/allocation lane, not a claim that the original skill lane has found winners.
4. **Exact fee-state arithmetic is not an exact capital-sized counterfactual.** It can explain fees on the observed pool path. It cannot establish what prices, routing, arbitrage, or competing liquidity would have been if the vault had deployed a materially different amount or distribution of liquidity.
5. **Fees and exploration must be tested at the investor/portfolio level.** Separate sleeve profits can produce incentive fees while the aggregate vault loses to passive. Trial losses, onboarding, checkpoints, ongoing meter costs, allocation changes, hedge collateral, and failed trials must enter the same economic ledger.

**Conditional recommendation:** use a mandate-aligned, unhedged product as the default, with a predeclared passive baseline, net relative-NAV accounting, and a separate static configuration lane. Retain delta-adjusted/full-max comparisons as diagnostic evidence of dynamic skill. Do not market a “hedged” class until it has an actual hedge-inclusive NAV and net out-of-sample results. This is a research recommendation, not a product decision or an assertion that an active strategy will succeed.

## 2. Evidence discipline and local findings

### Evidence labels

- **[E] External fact:** checked in a primary paper, official documentation, or pinned upstream source. A documentation statement is not independent proof of deployed behavior or realized profitability.
- **[R] Repository-reported result:** a number or empirical interpretation reported by the project. Not independently reproduced here.
- **[M] Methodology check:** established by reading the local scripts/documents or checking file contents; not by rerunning the experiment.
- **[D] Deduction:** an economic/accounting implication, with its assumptions stated.
- **[P] Proposal:** a recommended design or future experiment, not an existing result.
- **[U] Unresolved:** evidence or a product choice is still missing.

Local references below are relative to `/Users/mac/Work/atrium-hack`. Existing local `[V]`, `[N]`, or “truth” labels are not adopted as independent verification. No simulations, statistical calculations, or return metrics were rerun or reproduced for this note; the accounting formulas are deductions. No datasets were downloaded, dependencies installed, contracts changed, or deployments performed.

### What the latest results actually support

| Finding | Evidence and precise local reference | Economic interpretation |
|---|---|---|
| The original score uses three comparators. | **[M]** `UHI11_CANARY_IDEA.md:16–22`, especially line 19. | A full-twin-only winner is not necessarily a winner against the intended rule. The fee sentence refers to a “twin index” without fully specifying how the three-comparator score becomes a lifetime fee hurdle. |
| Every reviewed research comparator is full-range. | **[M]** `research/lab/real/pools/judge.py:351–366,371–381,456–469`; `research/lab/real/pools/pipeline.py:13–18`; `research/lab/real/pools/persist.py:17–20`. | Static strategies in the candidate list are not candidate-specific own-range benchmarks. A non-full incumbent is also not independently simulated as the paired comparator in these scripts. |
| Cross-window hedged positives are reported to persist. | **[R]** `research/CANARY_RESEARCH_ROUND2.md:185–194`: 45/58 repeat winners; median next-window hedged excess +4.2% APR. | Promising evidence for a restricted family under the full-twin synthetic score; not evidence of full-max success, executable hedge profitability, or net depositor gains. |
| Active-family raw excess is mostly negative. | **[R]** Same file, `:190–191`: next-window medians of −10.4% APR for recentre, −12.9% range-order, −16.2% trend, and −42.5% volatility-scaled configurations. The wide static range is reported near zero or better. | A favorable microstructure residual does not compensate the unhedged customer automatically for a different inventory path. These are the script's arithmetic excess-APR statistics, not compounded terminal relative wealth. |
| Promotions are rare and late in the pipeline experiment. | **[R]** Same file, `:192`: 10/260 promotions, 9 classified as true winners, median day 160; the remaining 5–30-day annualizations are explicitly unusable. | There is no demonstrated post-promotion economic payoff from this short remainder. **[M]** “True winner” is classified using the entire window (`research/lab/real/pools/pipeline.py:18`), a retrospective diagnostic rather than information available at promotion. |
| The pipeline is a score/promotion harness, not a net vault. | **[M]** `research/lab/real/pools/pipeline.py:17–32`: uncapped internal `W`, seven consecutive qualifying daily epochs, and daily raw gates; no portfolio allocation, fee settlement, notice/exit, or succession ledger. | Calling it end-to-end does not establish end-to-end investor economics. Its uncapped evidence wealth is also not identical to the concept's capped wealth dynamics. |
| Persistence transfers configurations, not state. | **[M]** `research/lab/real/pools/persist.py:5–20` matches configuration names in independently produced summaries. `research/CANARY_RESEARCH_ROUND2.md:9–13,187` calls the windows contiguous, but the date table has a gap between 2026-04-26 and 2026-05-20. | Useful configuration-transfer evidence, not a continuous live record carrying inventory, accrued fees, hedge positions, HWM, or promotion state. Reusing regimes and correlated pools does not make 58 independent prospective trials. |
| The cbBTC filename concern is partly resolved. | **[M]** `research/lab/real/pools/persist.py:5–9` reads `_gap.json`; Round 3 names `_gap2.json` (`research/CANARY_RESEARCH_ROUND2.md:177–181`). On review, `research/lab/real/pools/sum_usdccbbtc3000_gap.json` and `research/lab/real/pools/sum_usdccbbtc3000_gap2.json` are byte-identical; both identify `swaps_usdccbbtc3000_gap2_exact.json` at line 2 and the same twin statistic at line 3. | The filename mismatch alone is **not** evidence that persistence consumed the corrupted run. **[U]** The reported aggregate still lacks a checked command/configuration/input-hash manifest. The rule for deleting the reported spike rows also needs prospective, economically justified treatment of such states. |
| Statistical significance is not dependence-adjusted. | **[M]** `research/lab/real/pools/judge.py:451–453,462–469` uses ordinary daily mean/std t-statistics; the caveat is explicit in `research/CANARY_LEARNING_PATH.md:208–215`. | Winner counts and bootstrap calibration should not be presented as independent, multiplicity-adjusted proof of persistent exploitable alpha. |
| Earlier Canary totals omit incentive fees. | **[R/M]** `research/CANARY_NOVELTY_WRITEUP.md:56–66` reports protection versus naive full allocation and explicitly says “Fee on excess not charged” at line 57. | Limiting a bad manager's exposure can be better than blindly allocating 100% to it. That is not the same test as beating a no-manager passive alternative after Canary's costs. |

Round 3 supersedes earlier broad “no winners” statements for some pools (`research/CANARY_RESEARCH_ROUND2.md:205–216`). Its reported winners remain pool-, regime-, candidate-family-, and methodology-specific.

## 3. Which return should a depositor value?

### 3.1 The paper supports attribution, not a universal hedging mandate

**[E]** Milionis, Moallemi, Roughgarden, and Zhang's *Automated Market Making and Loss-Versus-Rebalancing* decomposes LP dollar P&L, within its model, as:

```text
LP P&L = market-exposure P&L + fees − LVR
       = integral of risky-asset holdings against price changes + fees − LVR.
```

The relevant result is Theorem 1, Eq. (13), with the discrete empirical approximation in §7.1, Eqs. (24)–(26). The familiar `sigma²/8` is the instantaneous LVR/value ratio for the stylized constant-product case, Eq. (19); it is not a universal annual loss estimate for every concentrated range, jump process, fee tier, or execution environment. Concentrated liquidity has greater LVR per dollar in the paper's range-order example (§6, Examples 4–5).

Most importantly, **§5.2 explicitly says that the decomposition does not imply investors should hold market-neutral strategies or delta-hedge their investments**. §§7.4–7.5 distinguish frictionless empirical attribution from practical spreads, trading fees, short/margin costs, and markouts. The paper's empirical illustration is a particular Uniswap v2 WETH/USDC sample from 2021–2022, not a result about Canary's v4 strategies. [S1]

**[D]** For an unhedged candidate and passive alternative, the economic difference contains both their microstructure differences and their different asset exposures:

```text
candidate-minus-passive P&L
  = differential market-exposure P&L
    + differential fees/adverse selection
    − differential operating costs.
```

Being in the same pool does not make their holdings or delta paths equal. A customer who chose ETH exposure may dislike a strategy that earns a good residual while underexposing them in a rally; another customer may deliberately prefer that lower exposure. Raw returns can be noisy for detecting microstructure skill, yet remain the appropriate delivered-outcome measure for a clearly specified unhedged mandate.

### 3.2 What “hedged” means in the replay

**[M]** `research/lab/real/pools/judge.py:216–221` adds fee tokens to idle holdings and computes synthetic P&L as `dI0 * reference_price + dI1`. This removes the marked price-change component algebraically. It does not open or fund a short, execute a rebalance on a hedge venue, or keep a hedge cash/margin account. The normalization uses the preceding marked LP value, not the NAV of a separately funded LP-plus-hedge portfolio.

The endpoint judges subtract the previous checkpoint's delta times the price move (`research/lab/real/pools/judge.py:253–257,333–336`). Continuous-reference “truth,” daily endpoints, and oracle-clock endpoints therefore measure different approximations. Rank agreement with “truth” is agreement with that synthetic target, not proof of realized net hedge returns.

Some LP costs are present: later conversions pay pool fee plus an extra spread/cost, $5 default gas, and an unfavorable pool/reference basis (`research/lab/real/pools/judge.py:18–23,114–119,122`). Range-order moves also spend modeled gas (`:171–179`). However:

- Initial positions are constructed directly at entry (`:94–106`); a common funded wallet's onboarding swaps/mints and asset-mix costs are not established by that construction.
- No executed hedge trades, signed funding receipts/payments, borrow costs, hedge slippage, collateral opportunity costs, liquidation losses, or closing costs appear in the hedge ledger—because there is no such ledger.
- Idle accrued fee tokens have their own exposure and compounding policy. That policy must match the actual product and its benchmark.
- The reference has a whole-hour median basis adjustment (`:53–58,299–300`). A prospective evaluation must use causally available marks and separately report real token/venue basis, rather than assuming the adjusted reference is executable.

The correct label is **“synthetically delta-adjusted LP performance, net of the replay's modeled LP action costs.”** “Hedged depositor return” is not established.

### 3.3 Two economically different hedge products

**[P]** If a hedge is eventually offered, choose one explicit target:

1. **Passive-exposure-matched:** hedge the candidate's delta difference to the selected passive LP. At matched notional, the theoretical hedge quantity is the passive's risky-asset holdings minus the candidate's. It can require a long or a short, and leaves the customer with the passive mandate's directional exposure.
2. **Market-neutral:** hedge the candidate's full relevant asset exposure. Compare it to an equally funded passive-plus-hedge alternative, not an unhedged passive LP.

These are not interchangeable. Collateral and idle buffers must be inside total investor capital in both arms; a $1M LP plus externally supplied hedge margin is not a $1M market-neutral vault. **[E]** Derive's official documentation illustrates why an executable hedge has signed funding, perpetual/spot mark differences, collateral haircuts, and capacity caps. Funding may be income or expense; it is not universally a fixed drag. This is evidence of required accounting categories, not a recommendation or verified Canary integration. [S5]

**[D]** The unit of account also matters. A token0/token1 delta adjustment on ETH/LINK is not automatically USD neutrality. Wrapped-BTC/BTC basis, stablecoin depegs, and exposure to the numeraire token remain economically real. The mandate must specify token quantities, reporting currency, acceptable beta/range/gamma, liquidity, and stress exposure.

**[E]** Smilee explicitly separates same-range LP-relative APY from total vault performance and allows positive APY with negative performance. That is an instructive disclosure precedent, not proof of Canary's economics or a verified curator-fee mechanism. [S6]

## 4. The benchmark is a product choice, not just a measurement primitive

### 4.1 Full-range, own-range, and incumbent answer different questions

| Comparator | Useful question | Limitation |
|---|---|---|
| Full-range passive LP | Did management improve on a simple, broad LP allocation? | Different concentration, inventory, and risk can explain excess. Full-range is not every customer's best feasible passive alternative, especially for stable pairs. |
| Frozen own-entry-range passive portfolio | Did subsequent active decisions improve on leaving the original configuration alone? | Intentionally gives no credit for the initial range choice. Entry time, liquidity sizing, fee handling, residual cash, and subsequent flows must be specified. |
| Incumbent over a common evaluation interval | Is replacement better than retaining the existing manager/policy? | A weak or sandbagged incumbent is not an acceptable external fee hurdle. A changing incumbent is also an unstable lifetime HWM reference. |
| Depositor-selected passive mandate | Did the delivered product improve on the alternative the customer actually chose? | It is a contractual opportunity-cost benchmark, not proof that all beta, variance risk premia, or range-selection effects have been removed. |

**[D]** Keep the own-range portfolio frozen at entry for the dynamic-skill comparison. Resetting it opportunistically after losses or redefining “own range” each epoch changes the question and can erase bad decisions. A multi-position candidate needs a defined frozen *portfolio*, not merely one range of comparable width.

For a new candidate, compare incumbent returns from the candidate's evaluation start, using comparable notional/flows and costs. Do not compare a new normalized candidate index with the incumbent's unrelated lifetime NAV level. For ongoing fees, keep the external baseline continuous across curator replacement; changing the signer is not fresh investor capital or a reason to forgive prior underperformance.

### 4.2 The static-twin identity is a genuine, narrow impossibility

For a genuinely static candidate `C` and an exact passive replica `R` with the same entry holdings, liquidity, range, fee treatment, and flows:

```text
h_C = h_R                     (before any extra management overhead)
e = h_C − max(h_I, h_F, h_R) ≤ 0.
```

**[D]** Such a candidate cannot earn positive dynamic-skill excess by construction. With extra curator costs, it is worse. This is a property of the benchmark rule, not evidence that static range selection lacks customer value.

The repo's two-lane proposal already recognizes this (`research/CANARY_NOVELTY_WRITEUP.md:87–95`). The later proposal to promote wide static bands (`research/CANARY_RESEARCH_ROUND2.md:196–199`) must specify the changed lane/hurdle. Positive static results against full-range alone cannot establish compatibility with the original full-max rule.

**Qualification:** some configurations named `static` in `research/lab/real/pools/judge.py` have stop/reopening behavior when `STOPB > 0` (`:107,124–154`). Those are not the identical unchanged portfolio assumed in the identity. Their active risk wrapper would need its own comparison; a strategy name alone does not establish exact replication.

### 4.3 The epoch-by-epoch maximum is deliberately harder than a feasible passive portfolio

**[D]** A maximum chosen after each epoch can select a different winning comparator each time. With common additive scoring conventions:

```text
sum over epochs of max(h_I, h_F, h_R)
    ≥ max(sum h_I, sum h_F, sum h_R).
```

It is therefore a conservative collection of tests, not necessarily an investable, self-financing passive portfolio. An investor could not costlessly switch into each epoch's winner after observing its return. This does not make the rule illegitimate: it can be an intentional high bar for a claim of dynamic skill. It does mean that “beat the max” and “beat the customer's passive investment” are different promises.

**[P]** Use the incumbent comparison for replacement, the frozen own-range comparison for active-decision attribution, and a stable external passive index for fee accounting. If the full-max skill claim is retained, report all three scores explicitly and test the exact combined rule. Do not silently substitute summed full-twin arithmetic APR for a flow-adjusted relative-NAV HWM.

## 5. Twin exactness and capital capacity

### 5.1 What can be exact

**[E]** Pinned Uniswap v4 source establishes the position accounting identity: fees owed are the inside-fee-growth difference multiplied by the position's existing liquidity, divided by Q128, with protocol rounding and unsigned wraparound conventions. `Position.update`, `Pool.getFeeGrowthInside`, and `StateLibrary.getFeeGrowthInside` specify the arithmetic. `Pool.updateTick` establishes tick initialization history; `Pool.modifyLiquidity` can clear unused tick state; the cached position snapshots are not automatically current. Protocol fees are removed before LP fee growth is updated. [S3]

**[D]** Thus a correctly specified fixed-liquidity replica can have exact *conditional fee accounting on observed state*. A future range snapshot requires valid endpoint history or a maintained reconstruction. A dust probe can initialize future accounting, but it does not manufacture missing historical range data, finance a benchmark position, or eliminate gas. An actual full-range LP also uses valid finite tick boundaries and amount rounding; the ideal `0..infinity` formula is not itself a wei-exact funded portfolio.

The repo reports fork/meter accounting checks (`research/CANARY_NOVELTY_WRITEUP.md:32`; `research/CANARY_LEARNING_PATH.md:163–177,221–227`). Those tests were not run here. The independently checked upstream identity should not be conflated with independent verification of Canary's meter or its economic benchmark.

### 5.2 Three counterfactuals that must not be conflated

| Method | What it establishes | What it does not establish |
|---|---|---|
| Observed fee-growth twin | A conditional accounting comparison on the actual fee/liquidity history. | Returns from replacing the vault's whole allocation with passive, if that replacement changes the pool. |
| Fixed-path replay with added-liquidity dilution | Estimated fee capture with the hypothetical liquidity in the denominator, holding historical prices/order flow fixed. | Self-consistent swap sizes, tick traversal, prices, arbitrage, routing, or competitor responses at the new capacity. |
| Funded live paired sleeves plus capacity tests | Actual small-sleeve costs/returns under shared conditions and observed performance at tested sizes. | A guarantee that the same per-capital edge persists at incumbent-scale AUM or a different regime. |

**[M]** The replay does include fee-share dilution: `L_candidate / (L_segment + L_candidate)` (`research/lab/real/pools/judge.py:190–205`). It is incorrect to say it ignores all self-liquidity. But prices and historical segment amounts are retained, and each strategy is simulated separately (`:29–50,339–342`). This is not a simultaneous allocator with all candidate, incumbent, and benchmark liquidity sharing one endogenous pool path.

**[E]** FLAIR supplements LVR with LP competition and fee return on capital. §2.3 explicitly includes the new LP's liquidity in the fee-share denominator and warns that maximizing fee capture need not maximize profitability. Its illustrative quadrants are synthetic, not empirical evidence that Canary will earn an edge. [S2]

**[D]** Capacity cannot be awarded solely from a return score measured on a small trial. Larger allocations can dilute their own fees, change execution, attract competition, and require more hedge liquidity. The repo itself reports strong size decay for static stable bands (`research/CANARY_NOVELTY_WRITEUP.md:88–89`), and flags implausible thin-pool fixed-path outcomes (`research/CANARY_JUDGE_REPLAY.md:9–11`). These are reasons to demand a capacity curve, not independently verified quantitative forecasts.

**[P]** Maintain separate **evidence wealth** and **economic capacity** limits. A manager can accumulate evidence without automatically receiving `w0 × W` of the vault's capital. Increase deployable capital only while measured/conservatively estimated *marginal net benefit* remains positive and the aggregate portfolio's risk and funding budgets remain intact. Stress and liquidity limits must continue after promotion; a limit that disappears when the strategy becomes incumbent does not protect the capital it ultimately seeks (`research/CANARY_RESEARCH_ROUND2.md:201–203`; `research/CANARY_JUDGE_REPLAY.md:160–163`).

### 5.3 Exact fees do not imply outside economic value

**[E]** `StateLibrary.getFeeGrowthGlobals` and `Pool.State` explicitly warn that donations can inflate fee growth. [S3] **[D]** Self-funded flows, rebates from affiliated LP holdings, or paid-for promotion signals may move accounting metrics without creating net outside value. Analyze the curator's whole affiliated balance sheet and the future value of promotion, not only the sleeve's fee receipt.

The repo's assertion that same-range scoring cancels wash inflation (`research/CANARY_JUDGE_REPLAY.md:60–63`) is conditional on matching fee exposure. A frozen entry-range twin does not automatically match a dynamically moved range. This is an economic attribution limitation, not a claim about a checked exploit or a proposed security implementation.

## 6. Curator fees: relative HWM, flows, and clawbacks

### 6.1 Decide what the fee purchases

There are at least three fee bases:

- **Gross fees or positive absolute NAV:** can pay for passive fee-rich periods or market beta, and can ignore the passive opportunity cost.
- **Synthetic hedged excess:** can reward useful market-making residuals that the unhedged depositor does not receive.
- **Net excess over a disclosed, feasible product benchmark:** closest to the investor's opportunity cost, but still depends on the benchmark's risk mandate and the chosen fee horizon.

**[P]** For the default product, use the third. Make the claim “incentive fees on net outperformance of the specified passive mandate,” not “payment only for proven skill” or “payment only for what any passive investor could not earn.” Keep any fixed operational/service charge explicit and separate.

**[E]** Benchmark-relative fees are not generally novel: Derive documents a spot-asset-denominated HWM, dilutive fee-share mints, settlement before deposits/withdrawals, and a continuing curator stake floor. Yearn documents report-based gains/losses and fee/refund accounting, and allocation incorporating performance fees, gas conditions, buffers, and strategy limits. Neither source validates Canary's twins or economic selection rule. [S4, S7]

### 6.2 A dimensionally complete relative-HWM example

The following is **[D/P]**, an illustrative accounting convention for one homogeneous investor series, not a claim about current contract behavior.

Let:

- `A⁻` be series assets immediately before the new performance fee, already net of operating/trading/hedging/discovery costs and previous fees;
- `S` be existing series shares, `p⁻ = A⁻/S` its share price in the chosen unit;
- `b(t) > 0` be the predeclared passive benchmark value per original normalized share, with the same entry origin;
- `r⁻ = p⁻/b(t)`, `H` the recorded post-fee relative HWM, and `φ` the incentive-fee rate (`0 ≤ φ < 1`).

Then a possible fee in asset units is:

```text
F = φ × S × b(t) × max(0, r⁻ − H).
```

The factor `S × b(t)` matters: a ratio difference alone is not an amount of payable assets. If payment uses share dilution rather than asset transfer, mint:

```text
new fee shares = F × S / (A⁻ − F),     assuming 0 ≤ F < A⁻.
p⁺ = A⁻ / (S + new fee shares).
H_new = max(H, p⁺/b(t)).
```

The fee shares then have value `F` at the post-mint price, and existing investors bear the same economic deduction. Rounding, eligibility, and cohort attribution need explicit conventions. A nominal share mint is a fee even though assets never leave the vault. Derive's documentation provides a concrete post-fee-HWM/settle-before-flows precedent, not proof that a single global HWM resolves all entry-cohort fairness. [S4]

### 6.3 Relative-only versus absolute-plus-relative hurdles

**[D]** A relative HWM can rise while both candidate and passive lose money. It then pays for losing less than the chosen alternative. That can be appropriate for an explicitly benchmark-relative institutional mandate; it is not “no fees while depositors lose.”

**[P]** For a consumer-facing default, consider requiring both a relative HWM and an absolute capital-recovery HWM before crystallizing performance fees. The payable profit should be bounded by the smaller of the two positive dollar profit bases, rather than charging once for each hurdle. Record both consistently after fees. The cost is deliberate: genuine relative value during a market drawdown may go unpaid, reducing incentives for defensive management. Do not add this silently if the target depositor explicitly wants relative compensation in down markets.

A relative HWM also does not make fees fully symmetric over time. Positive excess can be crystallized and withdrawn before a later shortfall. The repo recognizes this option-like risk (`research/CANDIDATE_PASSIVE_TWIN_FEE.md:22–25,34–35`).

### 6.4 Flows and late entrants

The proposal that late depositors take an entry snapshot is a useful starting point (`research/CANDIDATE_PASSIVE_TWIN_FEE.md:12–15`), not a complete equalization policy.

**[P]** Specify and test:

1. **Common origin:** each fee series starts its strategy and passive account at the same time, funded with the same starting wallet value. Charge each alternative's actual onboarding/asset-conversion costs. Define static-range and leftover-cash handling at entry.
2. **Settle before flows:** bring marks, costs, and accrued fees current before issuing/burning shares, so a new deposit is not mistaken for earned NAV and withdrawals cannot escape accrued obligations.
3. **Cohorts or equalization:** use entry series or an economically equivalent equalization mechanism. A late entrant below an old HWM should neither inherit another cohort's unrecovered loss nor subsidize fees on its recovery. A late entrant after a gain should not pay for value earned before entry.
4. **Mirrored counterfactual flows:** define whether redemption mirrors economic units, cash amounts, or in-kind assets. Maintain the corresponding passive claim. Fee-share issuance is not an external investor deposit into the passive account. State how cash-conversion/exit costs enter comparisons.
5. **Allocation changes:** additional capital to a sleeve is a flow, not alpha. Its benchmark capital must change consistently; changing candidate weights cannot reset accrued drawdowns.
6. **Continuity:** curator changes, strategy-version restarts, and benchmark amendments must not discard the investor's existing HWM/shortfall. A baseline amendment needs a prospective, disclosed transition, not hindsight range selection.

An entry snapshot by itself does not prove these outcomes, or justify a “no per-depositor complexity” economic claim.

### 6.5 Avoid fees on winning sleeves while the vault loses

**[D]** In general, the sum of positive sleeve profits exceeds the positive part of their aggregate profit. Separate sleeve HWMs can therefore pay several curators while discovery losses and other sleeves leave the same depositor worse off than passive.

**[P]** Cap total paid performance compensation by the disclosed aggregate fee rate applied to the investor series'/class's **aggregate net relative-HWM surplus**, including unsuccessful trials and common overhead. Compute this budget before the new performance charge, but after non-performance costs and previously paid fees. Sleeve contribution scores can allocate that fee budget; they should not create additional payable surplus. If separate sleeve fees are commercially necessary, disclose that they can be paid during aggregate underperformance and do not promise portfolio-level excess-only compensation.

### 6.6 What a bond or clawback can actually promise

**[P]** Distinguish three commitments:

- **Deferred fee vesting:** retains earned fees long enough for losses/recovery to be recognized.
- **Clawback of previously paid/escrowed compensation:** recovers a specified amount from specified fee vintages.
- **Benchmark-loss insurance:** transfers additional capital to compensate a passive shortfall.

They are not interchangeable. Any refund is capped by collectible escrow/bond assets, with valuation haircuts and possible correlation between collateral value and portfolio losses. Derive's documented stake floor—greater of $10,000 or 1% of vault value—is alignment capital, not a guarantee that shareholders are made whole. [S4]

Define the vesting horizon, maximum liability, eligible loss events, claim beneficiaries after an investor exits, and which curator remains liable after succession. Do not reward resets that crystallize gains under one identity and leave losses with a new version. A slash/refund is compensation or subsidy, not generated investment alpha; report outcomes with and without those transfers. The proposed “Beat passive or get the difference back” language is defensible only with a prominent, funded cap (`research/CANDIDATE_PASSIVE_TWIN_FEE.md:34–35`).

## 7. Discovery capital: useful experimentation is not free

### 7.1 Who pays?

The funding question is explicitly unresolved in the original idea (`UHI11_CANARY_IDEA.md:69–70`) and the candidate note (`research/CANDIDATE_PASSIVE_TWIN_FEE.md:37–38,54–56`). Real LP sleeves require assets. Virtual twins require accounting and usually transaction/infrastructure costs. Neither appears just because a comparison is observable.

| Funder | What must be charged to that funder | Main incentive tradeoff |
|---|---|---|
| Curator | Trial principal, onboarding, rebalances, checkpoints attributable to the trial, possible hedge margin, and failed-trial losses. | Strong alignment, but favors wealthy curators and does not show that a customer-funded allocator makes money. Success at the curator's small size may not scale. |
| Opt-in exploration depositors | Their share of all exploration costs and losses, with an aggregate budget and explicit risk consent. | Best match between experimentation and who bears it; patient investors can subsidize benefits later entrants receive. |
| DAO/launch sponsor | Grants, gas subsidies, research infrastructure, and any loss support. | Can fund a public good, but must not be represented as sustainable depositor yield. Publish subsidized and unsubsidized economics separately. |
| Ordinary passive depositors | Any allocation diverted to candidates or common costs deducted from them. | Unacceptable to call their product passive/no-manager-fee while hiding recurring exploration spending. It requires explicit mandate and pricing. |

**[D]** Early trial fee income is structurally small: approximately `fee rate × trial capital × eligible annual excess`, before fixed expenses. The repo's own reasoning says a stress-capped tight trial has roughly 0.016% of pool NAV/year of pre-curator-fee edge at its illustrative weight (`research/CANARY_RESEARCH_ROUND2.md:201–203`). This is a repo-reported design inference, not an independently checked business forecast. Promotion's future income is the main prize; it can attract patient skill, but also subsidized signal inflation and tail-risk strategies.

**[P]** A feasible starting arrangement is curator-funded or explicitly sponsored small trials, with a limited opt-in exploration class only after net economics are credible. Reimburse bounded, documented operating expenses if needed; do not pay discovery bonuses merely for gross volume/fee growth or hitting an evidence threshold.

### 7.2 Budget the whole portfolio of experiments

**[D/P]** Size discovery from the investor's acceptable **aggregate** spend/loss, not a fixed 1% promise to every entrant. Count simultaneously active candidates, correlated stress events, repeated restarts, affiliates, and the opportunity cost of displaced passive capital. Individual sleeve isolation does not bound repeated cumulative exploration spending, and a per-candidate stress cap does not bound the promoted incumbent.

A complete lifetime discovery budget must reconcile cash expenses and the passive opportunity cost. An incremental-economic-cost schedule is:

```text
incremental onboarding, asset-conversion and LP-minting expense
+ incremental strategy actions, metering, checkpoints, oracle/keeper charges
+ incremental hedge execution and signed financing, where applicable
+ incremental promotion/reallocation, exit and compensation expense
+ passive-minus-trial investment P&L before those separately itemized expenses
  (including failed trials; investment gains reduce this term).
```

Here “incremental” means discovery minus its matched passive alternative. Use a common flow/valuation convention and count each expense and investment result once; do not add operating costs again to an already-net trial shortfall. Hedge collateral and idle capital stay inside both arms' total investor capital, so foregone deployment/yield belongs in the matched-capital comparison, not a duplicate shadow expense. This economic schedule is not the cash funding plan: LP principal, margin, gas reserves and cash losses still need an actual funder; hypothetical passive savings cannot pay a transaction.

Keep recurring burn and stress-loss budgets separate. A budget for one price-gap event is not a budget for six months of gas and failures. Publicly funded track records can also be free-ridden by later investors; specify whether the sponsor treats that as a public good or expects transparent reimbursement, rather than transferring past charges unpredictably to late entrants.

### 7.3 The fee-budget gate is not automatically self-financing

**[R]** Round 2 reports about $5.92/checkpoint at 658k gas, 5 gwei, and ETH $1,800; a $59 pool-fee trigger; and modeled checkpoint spending of roughly 2–4% of fees (`research/CANARY_RESEARCH_ROUND2.md:59–78,155–165`). It separately reports substantial always-on swap overhead (`research/CANARY_JUDGE_REPLAY.md:97`). These are historical/model assumptions, not today's guaranteed gas price or all-in operating cost.

**[M]** The research gate uses pool-level fee accrual and a timeout (`research/lab/real/pools/judge.py:318–327`), not a demonstrated balance of collectible vault/sleeve fees. The timeout can require a checkpoint even if the fee budget has not accrued. The report also acknowledges that inline checkpoint gas can cause aggregators to route around the pool (`research/CANARY_RESEARCH_ROUND2.md:78`).

**[D]** If Canary owns all relevant LP claims, pool revenue may approximate available revenue after other deductions. If it owns only a fraction, total pool fees are not its spending money. In either case, paying keepers from fees reduces depositor yield; charging swappers may reduce future fee flow. Gas is not made free by choosing who initially pays the transaction.

**[P]** Gate using *collectible net class/vault revenue*, reserve for timeout and stress periods, include always-on meter/events and per-sleeve scaling, and compare against a passive product without this overhead. Admission can depend on expected trial value and an operational revenue floor; “all pools can run candidates because selection will reject losers” ignores the cost of discovering the rejection. The empirical $1,000/day or 100-swap floor (`research/CANARY_RESEARCH_ROUND2.md:181–183`) is a sample-specific screen, not a universal break-even threshold.

### 7.4 Statistical evidence is not economic insurance

**[M/D]** A betting/evidence process can control a false-positive event under a specified conditional no-edge hypothesis and nonnegative-factor/bounded-loss conditions. The repo states these conditions and corrects earlier gap claims (`research/CANARY_JUDGE_REPLAY.md:99–107`; `research/CANARY_LEARNING_PATH.md:126–138`). Observed bootstrap rates below `1/M` do not establish that live losses are bounded or that the conditional null holds. A stop threshold is not proof that losses cannot overshoot it.

Economic consequences: evidence can arrive late, many candidates consume an error/spending budget, and a promoted winner can still lose much more capital after its limit changes. A per-candidate `1/M` claim is not a family-wide guarantee across pools, affiliates, retries, and repeated proposals. Passing a statistical test neither manufactures profitable opportunities nor compensates investors for a tail loss.

## 8. Limit the “no winner” and “optimal fee” claims

### 8.1 No possible winner

**[M]** `research/CANARY_FEE_POLICY_DESIGN.md:5–12` says no strategy can beat the twin in low-fee volatile tiers. `research/CANARY_JUDGE_REPLAY.md:175–177` infers that no timing signal can create a winner from a perfect-daily-on/off ceiling for the tested strategies. Those are stronger statements than the reviewed evidence supports.

**[D]** A ceiling over a particular family, action grid, capital size, hedge approximation, and cost/flow model does not cover all feasible LP strategies, intra-day decisions, execution advantages, fee designs, or future regimes. A small positive ceiling also is not literally a proof of zero positive excess. Pool-average negative microstructure surplus does not prove every conditional opportunity or competitive fee allocation is negative; FLAIR explains why individual LP competition matters. [S2]

Use: **“No economically persuasive winner was observed in the tested low-fee volatile-pool configurations and windows under this model.”** Separately, the identical-static-twin impossibility in §4.2 is a valid structural statement. Do not generalize either result to all LP management.

### 8.2 Dynamic fees are a promising separate lever, not guaranteed optimal economics

**[E]** Uniswap documents dynamic fees as LP swap fees, distinct from protocol/hook fees, and says optimal fees depend on volatility and uninformed flow. Baggiani, Herdegen, and Sánchez-Betancourt derive approximate controls in a specified model; their abstract explicitly identifies both higher-fee arbitrage-deterrence and lower-fee noise-attraction regimes, with inventory-sensitive policies. Neither source proves Canary's fixed `alpha × deviation` policy is universally optimal. [S8, S9]

**[R/M]** The local policy calls uncapped fees best in its replay (`research/CANARY_FEE_POLICY_DESIGN.md:27–38`), but also labels its counterfactual first-order and says a live test is required (`:49–55`). In `research/lab/real/pools/judge.py:48–50`, a dynamic-fee replay scales the fee parameter used to reconstruct fee income while retaining historical swaps and prices. Round 2 says arbitrage flow leaving cannot hurt and proposes shadow counterfactual revenue as go-live evidence (`research/CANARY_RESEARCH_ROUND2.md:124–135`).

**[D]** That last claim is conditional: losing an immediately adverse trade may help, but changes in routing, price correction, inventory duration, later retail execution, competitor liquidity, and gas can change future profitability. Counting all misclassified surcharged retail as lost is conservative in one dimension; it does not bound every endogenous downside. A cap bounds an individual fee, not aggregate yield loss.

Shadow logs can validate causal inputs, frequency, proposed quote costs, and a model's assumptions. They cannot reveal all orders that would disappear, reroute, or change size if the surcharge were actually charged. A weak/underpowered A/B does not convert a model into stronger causal evidence. Failure to certify an effect in 181 days is not proof that no longer or different experiment can certify it.

Finally, a pool-wide fee-policy gain and candidate-manager alpha are distinct. Passive twins also collect changed LP fees, although different liquidity distributions need not benefit identically. Do not credit the same common pool improvement twice—once as passive yield and again as unexplained curator skill. Keep policy pricing/governance separate from manager incentive compensation unless its incremental net effect can be identified.

## 9. Three feasible benchmark/product alternatives

These are economic alternatives; none is asserted to be profitable, built, or chosen by the user.

| Alternative | Benchmark and capital/fee objective | Advantages | Caveats and evidence needed |
|---|---|---|---|
| **A. Strict dynamic-skill tournament** | Preserve full-max delta-adjusted attribution against incumbent, full-range, and frozen own-entry portfolio. Static configurations are a separate baseline lane. Require delivered net performance/risk eligibility before customer capital or incentive pay. | Closest to the original anti-range-luck story; explicit distinction between configuration and active decisions. | Current full-twin-only results do not validate it. The ex-post max is a severe hurdle, and synthetic skill alone is not payable investor surplus. May legitimately produce no promotions. |
| **B. Mandate-aligned unhedged allocator — recommended default** | Investor chooses a disclosed passive baseline and risk envelope. Capacity/replacement depends on delivered net raw relative performance and risk at comparable capital. Fees use stable net relative NAV/HWM, with optional absolute recovery hurdle and portfolio-level fee cap. Delta/full-max scores are supplementary diagnostics. | Aligns compensation with what the class actually holds; permits useful configuration choices without pretending they are dynamic alpha; no external hedge required. | Raw comparisons have lower statistical power and can reward risk/asset-allocation choices. Constrain/disclose exposure and call it mandate outperformance, not pure market-neutral skill. Current evidence may support only a passive service with bounded discovery, not an active allocator. |
| **C. Actually hedged or passive-exposure-matched class** | LP plus executed hedge, cash and collateral form one NAV. Compare to the same capital in a passive portfolio with the same exposure target and feasible hedge policy. Fee only on net hedge-inclusive relative performance. | Directly tests whether the reported microstructure residual is economically harvestable; can serve a depositor who explicitly wants that exposure. | Execution, financing, collateral, venue/basis and liquidation economics can erase or alter the synthetic edge. Cross-pair/wrapper risks remain. External shorting capability cannot be replaced by the term “hedged-judged.” |

### Recommended concept revision, with caveats

**[P]** Prefer B as the public/default economic promise:

1. **Configuration lane:** choose a full-range or risk-appropriate static baseline prospectively. Pure static changes do not earn the dynamic-skill performance fee. If range-selection/service expertise is commercially valuable, charge a transparent fixed/operating fee or separately specified, out-of-sample-tested allocation service fee—not the identical-own-twin skill fee. A profitable stable band is still a concentrated depeg-risk allocation, not risk-free cash yield.
2. **Management lane:** reward net mandate-relative value, with the incumbent used as a replacement comparison and the own-entry portfolio used to explain active decisions. Preserve the external fee baseline and investor loss history across succession.
3. **Discovery lane:** fund and cap experimentation explicitly, including common costs and failures. Evidence does not force capacity if the intended deployment size fails the economic/risk test.
4. **Optional future C:** only after an executed hedge product clears the net-vault test. Until then label hedge scores analytics, not an investor share class that delivers hedging.

This relaxes the original promise of paying exclusively for range-independent, direction-independent skill. The narrower replacement promise is auditable economic accounting against a chosen passive mandate. If the project's defining ambition is instead strict active-skill attribution, select A and accept that the present evidence does not yet establish a winner. Dynamic fees should remain an independently evaluated depositor-facing setting, not the fallback proof that manager selection has alpha.

## 10. Concrete out-of-sample and net-vault validation protocol

Everything below is **[P]**, not a performed experiment. The numeric durations, error budget, and stress multipliers are proposed test policy, not estimates of required statistical power or guaranteed protection.

### 10.1 Freeze the question before looking at more outcomes

- Record the chosen alternative A/B/C, depositor currency/exposure, passive portfolio, frozen own-entry portfolio, incumbent comparison, fee rate/HWMs, cost payers, capital limits, stops and promotion rule.
- Register candidate versions, allowed adaptation, pool admission, all restarts, parameter selection, data exclusions, and total candidate/pool error budget. Treat previously inspected/tuned regime windows as exploratory, not newly untouched holdouts.
- Use genuinely prospective or untouched chronological data. As an initial policy, require at least a **180-day discovery period and a separate 180-day post-promotion economic evaluation** for a promotion claim. Extend or declare inconclusive if uncertainty remains; late promotion is not permission to annualize its final week. Seek replication in another independently selected period/regime rather than treating correlated pool copies as independent samples.
- Predeclare whether the claim is static configuration value, dynamic full-max skill, net unhedged mandate value, or executable hedged value. Do not change the winning definition after seeing which metric is positive.

### 10.2 Use matched-capital controls

Compare, with the same external funding/withdrawal contract and a common start:

1. **Feasible passive alternative:** no active selection or unnecessary Canary overhead; include its real onboarding, collection/compounding, and exit costs.
2. **Canary with no challengers:** the chosen baseline plus unavoidable platform/meter/checkpoint expenses. This separates platform overhead from discovery value.
3. **Actual candidate allocator:** live/funded or fully ledgered candidate/ incumbent allocations, failed trials, promotion/notice effects, fee settlement, cash buffers and exits.

For C, all three relevant arms must include their specified hedge exposure target and total margin/idle capital. A paper matched-delta subtraction is a diagnostic fourth series, not the investor control. For A, calculate the exact full-max score, not only the full-twin proxy.

### 10.3 Required economic ledger and primary outcomes

Include timestamped LP holdings and fee tokens, actual conversion fills and slippage, mint/burn/collection/rebalance costs, all meter/checkpoint/oracle/keeper expenses, investor and sleeve flows, allocation competition, curator/platform fee dilution, escrow/slash transfers, and terminal exit value. For C add hedge quantities/fills, bid/ask and market impact, signed funding/borrowing, realized/unrealized hedge P&L, collateral/cash yields and opportunity costs, failed fills, margin events and closeout.

Primary measures:

- **Compounded, flow-unitized net relative NAV**, not the sum of daily arithmetic return differences divided by years.
- **Matched-flow investor terminal wealth and distributions** in the selected currency, with account/cohort outcomes for early and late entrants.
- **Aggregate net allocator excess after all discovery and compensation**, including unsuccessful candidates—not only the winning sleeve's pre-fee excess.
- Drawdown, specified gap/stress loss, liquidation/forced-exit losses, time out of range, idle capital, and total recurring burn; report both absolute and passive-relative outcomes.
- Subsidized and unsubsidized results separately; refunds and grants must not be described as generated investment returns.

Reconcile actual portfolio changes to the cash-flow ledger. Keep synthetic attribution, observed fee-state twins, and capital-sized counterfactual estimates as separately labeled series.

### 10.4 Proposed pass/fail criteria

| Gate | Proposed acceptance criterion | What failure means |
|---|---|---|
| **Delivered value** | Positive net compounded excess versus the chosen feasible passive control over each predeclared evaluation block, and a positive one-sided 95% dependence-adjusted lower confidence bound for the primary net-excess measure, with multiplicity controlled across the registered family. | No supported depositor-value claim. If the sample lacks power, say inconclusive; do not substitute synthetic t-statistics or a short APR. |
| **Value of the platform** | The allocator's aggregate benefit exceeds its no-challenger Canary control **and** the no-extra-overhead passive alternative after all fees and trial burn. | Rejecting naive bad managers may still be useful, but it has not paid for this product versus passive. |
| **Risk mandate** | No breach of preregistered exposure, aggregate stress-loss, recurring-spend, or margin constraints; post-promotion constraints remain active. | Economic risk eligibility fails even if a return estimate is positive. Historical coverage of a 20% gap is not a future loss guarantee. |
| **Capacity** | Validate at trial size and planned higher allocations, for example staged 1×/5×/20× trial capital, through intended incumbent size. Net marginal benefit must remain positive under execution/fee competition and collateral limits. | Evidence may be valuable, but do not grant unsupported economic capacity or extrapolate a small sleeve's APR. |
| **Cost robustness** | Net excess remains nonnegative in a preregistered sensitivity with twice measured gas/execution expense and separately adverse, empirically justified funding/basis scenarios. | The edge is too dependent on optimistic cost or financing assumptions for the proposed mandate. Signed funding must not be indiscriminately treated as always negative. |
| **Fee/accounting fairness** | Entry/exit, loss-recovery, late-deposit, allocation-change, and curator-replacement scenarios reconcile; no fees on pre-entry gains, no drawdown reset, and total payouts respect the aggregate series fee budget. | The excess-only fee claim is not economically specified, regardless of positive sleeve returns. |
| **Strict-skill claim, if retained** | Held-out candidate results pass the specified incumbent, full-range, and frozen own-entry comparisons under the exact rule; distinguish unchanged static portfolios from active stop wrappers. | Full-range-relative success alone cannot support the original dynamic-skill claim. |

For statistical inference, resample coherent **time blocks jointly across strategies/pools** or use an appropriately specified dependence-robust method; preserve common shocks and serial dependence. Register all candidate searches and optional looks. A bounded-loss conditional-null e-process may be appropriate if its assumptions are defensible; mean-removing an empirical series does not itself establish that conditional null. A family-wide proposed 5% error budget is not provided by selecting `M = 50` separately for every candidate and retry.

Also preregister economic exclusion handling: sparse pools, wrapper depegs, extreme pool/reference deviations, and interrupted trading. Do not merely delete costly states because they damage a hedge score; model the product's actual action/no-action and eventual exit consequences. Use only information available when decisions would be made, including a causal reference/basis policy.

### 10.5 Separate test for a dynamic-fee policy

Shadow observation is an initial measurement check. A causal net-yield claim needs a prospective design that exposes actual routing/volume/inventory responses—for example bounded randomized policy **time blocks** with appropriate controls and enough recovery time for carryover effects, rather than treating every swap in one shared state as independent. Track quote/execution costs, arriving flow, observable quote/routing outcomes, estimates of suppressed/re-routed demand with explicit visibility limits, later adverse selection, competing liquidity, and gas. Compare total net LP wealth under the same exposure/capital mandate. Do not equate hypothetical surcharge receipts on unchanged historical swaps with collected revenue or a guaranteed optimum.

## 11. Unresolved decisions and evidence that would change this assessment

1. **Who is the target depositor?** Token exposure seeking LP, benchmark-relative defensive investor, or market-neutral yield customer? No universal benchmark serves all three.
2. **Which original promise is retained?** Strict full-max active-skill attribution or a mandate-relative allocation service? A static promotion lane needs an explicit change.
3. **What is the lifetime fee benchmark?** A specified passive index, a maximum of indexes, accumulated epoch scores, or a hedge-inclusive portfolio? These are not interchangeable; flows, fees and succession still need a complete convention.
4. **Does any predeclared candidate version win the full rule out of sample at intended capital?** Current reviewed summaries do not answer this.
5. **Can the synthetic residual survive an executed hedge and total-capital denominator?** No funded hedge ledger or hedge-inclusive net-vault result was reviewed.
6. **What is the unsubsidized exploration business model?** Who finances operating burn and unsuccessful trials during a promotion process reported to take most of a half-year?
7. **What are the capacity and aggregate stress curves after promotion?** Trial-sized evidence and candidate-only caps do not answer this.
8. **Can fee-state/provenance evidence be reconciled to prospective investor wealth?** Corrected cbBTC filenames now agree, but reproducible run manifests, causal data transformations, carried-state evaluation, and dependence/multiplicity controls remain missing from this review.
9. **Does the proposed fee policy improve real net LP wealth after market response?** The existing first-order/shadow evidence cannot guarantee it.

The strongest positive evidence that could change the verdict is not another in-sample hedged leaderboard. It is a preregistered, matched-capital, flow-reconciled **net investor outcome** that beats the chosen passive alternative after all fees, costs, exploration and any actual hedge, with constraints that remain in force at the intended deployment size.

## 12. Primary sources and dates

All sources were accessed **2026-11-19**. Undated documentation is explicitly identified; an access date is not a publication date. Upstream behavior is pinned where available. Primary sources establish economic reasoning or documented mechanics, not independent reproduction of local simulations.

### S1 — LVR and the distinction between attribution and investment returns

Jason Milionis, Ciamac C. Moallemi, Tim Roughgarden, Anthony Lee Zhang, *Automated Market Making and Loss-Versus-Rebalancing*.

- First arXiv submission **2022-08-11**; reviewed **v6 posted 2026-08-20**. The manuscript separately labels its initial version 2022-07-31 and current version **2026-05-03**.
- Full text: https://arxiv.org/html/2208.06046v6
- Version/submission history: https://arxiv.org/abs/2208.06046v6
- Relevant: §3/§3.1 assumptions; Theorem 1/Eq. (13); §5.2 hedging-not-mandatory and frictional-implementation caveat; §6/Eq. (19) constant-product LVR scale and concentrated-range examples; §§7.1, 7.4, 7.5 empirical hedge construction, frictions, and markouts.

### S2 — Fee competition and capital-dependent LP returns

Jason Milionis, Xin Wan, Austin Adams, *FLAIR: A Metric for Liquidity Provider Competitiveness in Automated Market Makers*, **2023-06-15**, reviewed v1 working paper.

- https://arxiv.org/html/2306.09421v1
- Relevant: §1.3 fee competition versus aggregate flow toxicity; §2.2 fee return on capital; §2.3/Eq. (3) feasible strategy set and inclusion of new liquidity in the denominator; warning that fee maximization need not maximize profitability. Illustrative quadrants are synthetic.

### S3 — Exact conditional fee arithmetic, initialization, protocol fees, donations

Uniswap v4-core source, pinned to commit **`bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6`**, author/committer date **2026-10-23** (verified through the GitHub commit API). This is the repository revision date, not necessarily the introduction date of each function.

- `Position.update`: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Position.sol
- `StateLibrary.getFeeGrowthInside`, globals and stale cached snapshots: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/StateLibrary.sol
- `Pool.modifyLiquidity`, `updateTick`, `swap`, `donate`: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol
- Revision metadata: https://api.github.com/repos/Uniswap/v4-core/commits/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6

### S4 — Benchmark-denominated HWM and fee-share/flow mechanics

Derive, *Vaults: Fees*, official documentation, **undated**.

- https://docs.derive.xyz/vaults/fees
- Relevant: “How fees are paid,” “Performance fee,” “Benchmark assets,” and “Withdrawing fees.” Documents share dilution, post-fee HWM, settle-before-flow ordering, and a continuing curator stake floor. It does not promise benchmark-loss reimbursement or establish a full-range LP-twin fee mechanism.

### S5 — Actual hedge financing, marks, collateral and capacity

Derive, *Perpetuals* and *Supported Products*, official documentation, **undated**.

- https://docs.derive.xyz/perpetuals
- https://docs.derive.xyz/supported-products
- Relevant: signed funding, perpetual-versus-spot marking, continuous P&L/funding settlement, collateral haircuts, risk universes and OI/supply/borrow caps. Specific live parameters should be rechecked for any proposed venue/product; no Canary hedge integration was verified.

### S6 — Relative LP APY is not total performance

Smilee, *Payoff, APY & Performance*, official protocol documentation, **undated**.

- https://smilee-finance.gitbook.io/arbitrum-docs/impermanent-gain/earn/payoff-apy-and-performance
- Relevant: same-range LP payoff comparison, APY components and total “Performance,” including positive APY with negative performance. This page establishes a payoff/APY benchmarking precedent, not a benchmark-relative curator performance-fee precedent.

### S7 — Net allocation, reporting and fee accounting

Yearn, *Yield Accrual in V3 Strategies* and *Yield Optimization in V3 Vaults*, official documentation, **undated**.

- https://docs.yearn.fi/developers/v3/yield_accrual
- https://docs.yearn.fi/developers/v3/yield_optimization
- Relevant: strategy/vault reporting, gain/loss and accountant fees/refunds, profit locking; off-chain allocation inputs including performance fees, gas checks, idle buffers, bounds and withdrawal/deposit limits. Useful economic architecture precedent, not validation of a passive-twin or full-max fee rule.

### S8 — Optimal dynamic fees are objective/model-dependent

Leonardo Baggiani, Martin Herdegen, Leandro Sánchez-Betancourt, *Optimal Dynamic Fees in Automated Market Makers*.

- First submitted **2025-06-03**; reviewed **v3 revised 2026-07-30**.
- https://arxiv.org/abs/2506.02869v3
- https://arxiv.org/html/2506.02869v3
- Relevant: abstract's approximate controls, inventory/external-price dependence, and two fee regimes. No universal optimality guarantee for Canary's deviation surcharge follows from it.

### S9 — Dynamic LP fees versus other compensation

Uniswap, *Dynamic Fees*, official developer documentation, **undated**.

- https://developers.uniswap.org/docs/protocols/v4/concepts/dynamic-fees
- Relevant: LP swap fee versus protocol/hook fee; volatility/uninformed-flow considerations; creation-time dynamic capability and periodic/per-swap adjustments. Fee adjustability is not proof of optimal fees or curator alpha.

### S10 — Limited Arrakis comparator; no verified equivalent fee benchmark

Arrakis Finance, official documentation repository, **undated pages**, reviewed tree revision **`46d63e1e5a0504c1803cd691d7ab57c7ff58fb56`**.

- Vault configuration/owner-controlled manager parameters: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/text/arrakisModular/architecture/configuration.md
- Manager fee configuration/collection and rebalance interface: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/text/arrakisModular/technicalReference/metaVaults/core/contract.ArrakisStandardManager.md
- Module manager-fee share and balances: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/autogenerated/abstracts/UniV4StandardModule.sol/abstract.UniV4StandardModule.md
- These establish configurable management and fee interfaces. The inspected generated specifications do **not** establish a benchmark-relative HWM or sufficiently specify the complete economic fee base to claim equivalence. No Arrakis integration, complete fee-source audit, or exhaustive prior-art search is implied. No novelty conclusion is based on failure to find an equivalent.
