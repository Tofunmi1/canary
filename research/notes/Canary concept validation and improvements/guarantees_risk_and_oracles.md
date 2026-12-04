# Canary: guarantees, ongoing risk, and oracle assumptions

**Independent concept validation — research date: 2026-11-19.**

**Question:** What, exactly, can Canary guarantee about false promotion, losses during small trials, malicious behavior after promotion, and oracle-dependent measurement? What conceptual changes would make its claims defensible?

**Scope:** IDEA-level reasoning, not a code-security audit or a deployment/readiness assessment. All six requested project documents were read in full, including their superseded banners and late Round 3. `CanaryMath.sol` and the research `theory.py` were consulted only to resolve the proposed rule and valuation semantics. Project replay results below are **reported evidence**, not an independently rerun data study. The mathematical counterexamples and identities are **independent derivations**. No simulation is treated as proof of a live-market assumption.

Source labels `[S1]`–`[S11]` link to primary material; dates and precise locators are collected in section 10. Local citations are relative to `/Users/mac/Work/atrium-hack` and refer to the files as read on the research date.

## 1. Bottom line

Canary has a defensible **conditional statistical selection mechanism** and a useful **bounded-exposure discovery idea**. Neither, by itself, proves that bad or malicious strategies cannot take over, or that an unhedged depositor's lifetime loss is bounded by the small betting-loss floor.

1. **The `1/M` theorem is conditional, not automatic.** It holds for one correctly constructed test under a conditional no-edge null and a nonnegative betting factor with appropriate conditional expectation. A stop trigger equal to `b` does not establish the necessary loss support. Clamping a negative linear factor to zero can create positive expected betting wealth even under a zero-mean score.
2. **Past edge is not future safety.** An honest and a sleeping malicious strategy can behave identically throughout qualification. A strategy can earn genuine historical edge and deliberately change behavior after receiving incumbent authority. Statistical evidence cannot rule this out.
3. **The pathwise loss identity is narrower than the product claim.** It concerns additive, scored excess at a particular exposure rule and fixed reference notional. It is not an absolute NAV guarantee. An arbitrary time-varying stress cap or allocation normalization does not preserve the advertised `-w0/kappa` floor merely because it lowers weights.
4. **Promotion currently changes the risk regime in the proposal.** Candidate stress caps do not cover the promoted incumbent. Notice and in-kind exit give a choice to leave; they do not contain losses for depositors who remain, or guarantee a transaction can execute before a jump.
5. **Hedged scoring is a measurement convention, not an implemented hedge.** Late Round 3 reports persistent hedged winners but structurally negative raw excess for active families. A previously passing raw gate did not repair next-window outcomes.
6. **Reference pricing and exit claims need precise semantics.** Hypothetical LP inventory after price restoration to the reference is not the actual inventory withdrawn at the current pool price. Chainlink heartbeat/deviation settings are update triggers, not hard freshness or accuracy guarantees. Oracle-free, pro-rata in-kind redemption can avoid a forced conversion, but remains conditional on chain, hook, accounting, and token availability.

**Best conceptual repair:** separate an evidence ledger from actual capital, loss, fee, and collateral ledgers; retain physical risk limits after promotion; define aggregate discovery and incumbent budgets; price the actual assets and explicit basis risks; and describe exits as conditional in-kind liquidity rather than unconditional capital protection.

## 2. Which version is being assessed, and what the evidence actually says

### 2.1 Document hierarchy

| Document | Relevant status and interpretation |
|---|---|
| `research/CANARY_MATHS.md` | Dated 2026-11-16; the banner at `research/CANARY_MATHS.md:3` supersedes the clipped rule. Its original identities and fee bound are useful only with their original accounting assumptions (`research/CANARY_MATHS.md:8–16`). |
| `research/CANARY_PROOFS.md` | Dated 2026-11-16; partially superseded at `research/CANARY_PROOFS.md:3`. Importantly, it explicitly calls the conditional null an assumption (`research/CANARY_PROOFS.md:10`) and distinguishes scored from real losses (`research/CANARY_PROOFS.md:25–29`). |
| `research/CANARY_JUDGE_REPLAY.md` | Dated 2026-11-18; contains the repaired rule, gap correction, loss interpretation, oracle judge, and candidate stress cap (`research/CANARY_JUDGE_REPLAY.md:99–107`, `research/CANARY_JUDGE_REPLAY.md:145–163`). Its own final section points to Round 2 for newer empirical results (`research/CANARY_JUDGE_REPLAY.md:289–291`). Its “valid” labels are not substitutes for checking assumptions. |
| `research/CANARY_RESEARCH_ROUND2.md` | Dated 2026-11-18; **late Round 3 (`research/CANARY_RESEARCH_ROUND2.md:175–216`) is the latest empirical account**. It strengthens persistence evidence but weakens the depositor-value and incumbent-protection story. |
| `research/CANARY_LEARNING_PATH.md` | Dated 2026-11-18; useful conceptual map, with methodology caveats (`research/CANARY_LEARNING_PATH.md:208–215`) and a stale-document map (`research/CANARY_LEARNING_PATH.md:229–240`). Its blanket summaries of “proven” results need the qualifications in this note. |
| `UHI11_CANARY_IDEA.md` | Originally 2026-11-16, updated banner at `UHI11_CANARY_IDEA.md:3`. The body and submission text still contain AIMD, old promotion wording, and “always available”/small-sleeve claims (`UHI11_CANARY_IDEA.md:16–23`, `UHI11_CANARY_IDEA.md:72–80`). The banner is the current-rule pointer; older form text is not the latest theorem. |

No proposal/source files were updated as part of this review.

### 2.2 Mechanism and four different quantities

The current conceptual score and wealth rule are:

```text
x_t = h_candidate,t - max(h_incumbent,t, h_full-range twin,t, h_range twin,t)
kappa = lambda / b
W_0 = 1
W_t = min(M, W_(t-1) * max(0, 1 + kappa*x_t))
advertised trial weight = w0 * W_(t-1)
stress-capped trial weight = min(advertised weight, budget / stress loss)
```

Sources: `research/CANARY_MATHS.md:9`, `research/CANARY_JUDGE_REPLAY.md:100`, `research/CANARY_JUDGE_REPLAY.md:145–163`; the arithmetic is disambiguated by `canary/src/CanaryMath.sol:73–88`.

Throughout this note, `x_t` means the **unclipped excess score**, not the token-0 holding, and `q_t` means the **actual allocation**. `W_t` is dimensionless evidence/capacity wealth; it is not a deposited asset balance.

| Quantity | What it can answer | What it cannot establish alone |
|---|---|---|
| Statistical wealth `W` | Evidence against a precisely stated score null. | Absolute NAV safety, absence of malicious intent, future profitability, or lifetime protocol-wide error. |
| Scored excess P&L | Relative, delta-adjusted performance under a specified benchmark and exposure convention. | Unhedged investor returns or realizable hedge proceeds. |
| Actual depositor NAV / token balances | Economic holdings, cash flows, fees, and losses in a specified numeraire. | An anytime-valid significance level unless separately modeled. |
| Exit availability | Whether a user can redeem actual pro-rata assets through an available transaction path. | Preservation of entry value, a guaranteed execution deadline, or a fixed cash conversion price. |

These distinctions are central, not disclaimers to append after a stronger claim.

### 2.3 Latest reported findings: useful calibration, not theorem verification

| Latest local finding | What it supports, and what it does not |
|---|---|
| After a revenue floor, mean-removed bootstrap crossings at `kappa=200`, `M=50` are **0.89%**, versus a nominal `2%` benchmark (`research/CANARY_RESEARCH_ROUND2.md:182–183`). | Descriptive calibration on the selected resampling model. It does **not** prove conditional no-edge, hard live loss support, or a 0.89% probability of future investor harm. |
| **45/58** selected hedged winners win again in the next reported window; median next-window hedged excess is **+4.2% APR** (`research/CANARY_RESEARCH_ROUND2.md:187–189`). | Meaningful persistence evidence for these configurations and sampled regimes. Not a guarantee for promoted/adversarial behavior or an implemented hedge. |
| Next-window raw excess is negative for active families; a prior-window raw floor of `-2% APR` still yields median next-window raw excess **-6.5% APR**, with only 27% positive (`research/CANARY_RESEARCH_ROUND2.md:190–194`). | The dual gate cannot currently stand in for an unhedged depositor-value test. A historical raw threshold is not a prospective lower bound. |
| End-to-end pipeline: **10/260 promotions**, 9 labeled true winners and 1 false, median day **160**, with 7 qualifying epochs (`research/CANARY_RESEARCH_ROUND2.md:192`). | A reported finite-sample operating point, not family-wise or malicious-takeover control. The author's 5–30-day post-promotion annualizations are explicitly unusable. |
| With a **0.5% stop**, median worst epoch is **-0.67%**, and **30/160** strategies have a worst epoch below **-1%** (`research/CANARY_RESEARCH_ROUND2.md:140–153`). | Stops reduce some observed losses but do not enforce `x >= -0.5%`. This directly undercuts interpreting “set b equal to the stop” as a support proof. |
| A simulated `0.5%/1h` judge detects **71/109** full-range-comparison winners over the earlier multi-window set (`research/CANARY_RESEARCH_ROUND2.md:113–122`); delayed pokes also produce score-level false alarms (`research/CANARY_RESEARCH_ROUND2.md:82–93`). | Feed/checkpoint choice affects measurement and power. “Omission only” is a description of particular runs, not a robust property of the judge. These counts should not be silently combined with the later expanded Round 3 totals (`research/CANARY_RESEARCH_ROUND2.md:205–216`). |
| Candidate stress caps leave the incumbent uncovered (`research/CANARY_RESEARCH_ROUND2.md:152–153`, `research/CANARY_RESEARCH_ROUND2.md:203`; `research/CANARY_JUDGE_REPLAY.md:160–163`). | Trials can be made small under a chosen stress model. The main exposure after promotion is a separate, unresolved risk. |

Further interpretation limits:

- The reported winner definition is primarily **hedged excess over the full-range twin**, not necessarily strict excess over the proposal's best-of-three benchmark (`research/CANARY_RESEARCH_ROUND2.md:17`). A static strategy identical to its range twin cannot earn positive strict excess against that twin. Configuration selection and active-manager qualification need explicitly different hypotheses, not interchangeable winner counts.
- Mean-removing and resampling daily scores preserves features of the empirical distribution; resampling the same days across candidates preserves some cross-candidate dependence. It does not establish the live conditional null or preserve serial dependence (`research/CANARY_RESEARCH_ROUND2.md:39`; `research/lab/real/pools/theory.py:19–20`, `research/lab/real/pools/theory.py:33–40`). Reported t-statistics do not correct autocorrelation (`research/CANARY_LEARNING_PATH.md:208–215`).
- The thin rising cbBTC window, the revenue floor, and the four dropped crash-window spike rows are material data/measurement decisions (`research/CANARY_RESEARCH_ROUND2.md:34`, `research/CANARY_RESEARCH_ROUND2.md:181–183`). Cleaning a disputed artifact can be appropriate for estimating normal performance; it is not evidence that live tails cannot occur. Retain the excluded states as explicit adversarial valuation/exit scenarios rather than deleting them from the safety question.
- The printed crash and main date ranges have a gap (`research/CANARY_RESEARCH_ROUND2.md:7–13`). “Next window” persistence is not necessarily an uninterrupted live post-promotion record, notwithstanding the later use of “contiguous.”

## 3. Statistical guarantees: the exact conditions and failure modes

### 3.1 A valid single-candidate Ville statement

**Independent derivation, using standard test-supermartingale theory [S1], [S2].**

Let `F_(t-1)` contain all relevant information available before the next score, including the past policy, benchmark/measurement rules, and information used to select the bet. A sufficient set of assumptions is:

1. `W_0=1`; `M>1` is a specified promotion threshold.
2. `x_t` is adapted and integrable.
3. `kappa_t >= 0` is finite and predictable: selected before seeing `x_t`.
4. Under the tested null, **for every epoch and relevant history**:

   ```text
   E[x_t | F_(t-1)] <= 0.
   ```

5. The linear factor is nonnegative almost surely:

   ```text
   1 + kappa_t*x_t >= 0.
   ```

Then, for a fixed upper cap,

```text
E[W_t | F_(t-1)]
  <= W_(t-1) * E[1 + kappa_t*x_t | F_(t-1)]
  <= W_(t-1).
```

The upper cap cannot increase the update. Thus `W` is a nonnegative supermartingale and Ville's inequality gives:

```text
P_H0(exists t: W_t >= M) <= 1/M.
```

This is an **anytime-valid Type-I error bound for that candidate/test and null**. Looking repeatedly or stopping at a favorable observed time is allowed. It is not a posterior probability that the promoted strategy is safe, and it is not an unconditional bound for every strategy colloquially called “bad.”

No independence or normality is required **if the conditional-null and factor assumptions actually hold**. A long-run zero mean, low Sharpe ratio, or absence of human skill is not the same assumption. A benchmark design does not, by itself, prove the null. The original project proofs acknowledge this at `research/CANARY_PROOFS.md:10`, `research/CANARY_PROOFS.md:25–29`.

### 3.2 The tight support threshold is `-1/kappa`, not a stop setting

For constant `kappa=lambda/b > 0`, the nonnegative-linear-factor condition is:

```text
x_t >= -1/kappa = -b/lambda.
```

For `0 < lambda <= 1`, `x_t >= -b` is sufficient but can be stronger than necessary. Only when `lambda=1` does a loss of `b` reach the killing boundary. At smaller `lambda`, an epoch loss somewhat beyond `b` need not kill wealth. The comments in `canary/src/CanaryMath.sol:75–79` and some project formulas use `b` where the exact boundary is `b/lambda`; use the exact threshold in a general statement. A correction measured beyond `b` can be conservative when `lambda<=1`, but is not the exact correction.

The relevant support is that of the **computed excess score** over the entire scored interval. It is not automatically:

- the action's configured maximum leakage;
- the sleeve's raw price loss;
- a stop trigger at an observed checkpoint;
- the worst loss in a finite replay; or
- an entry in a stress scenario table.

Score construction, benchmark gains, hedge resets, fee expenses, gaps, and the latency until a stop can execute all matter. A permissionless stop is an opportunity to submit a transaction after observing a threshold; it cannot retroactively prevent a discontinuous price move or guarantee timely inclusion. The proposal's own stop sweep records substantial overshoot (`research/CANARY_RESEARCH_ROUND2.md:140–153`).

### 3.3 Why clipping or flooring is not a free statistical repair

The superseded rule clips scores on both sides. A clipped score can have positive conditional mean even when the original excess score has mean zero: frequent small positive fees survive while rare large negatives are truncated. Therefore a theorem under `E[clipped score | past]<=0` can be mathematically correct but irrelevant to a claim under `E[raw excess | past]<=0`. The replay records an ETH loser reaching the cap under the clipped rule (`research/CANARY_JUDGE_REPLAY.md:34–37`).

The newer rule removes the upper score clip but still floors negative factors at zero. Let `(z)^+ = max(z,0)`. Exactly:

```text
E[(1 + kappa*x_t)^+ | F_(t-1)]
  = 1 + kappa*E[x_t | F_(t-1)]
    + kappa*E[(-x_t - 1/kappa)^+ | F_(t-1)].
```

The last term is a **limited-liability tail subsidy to betting wealth**. A zero-mean excess score does not make the floored factor fair. In a particular distribution, a sufficiently negative conditional mean might offset the subsidy; the point is that the mean-only null does not guarantee it uniformly.

Accordingly, losses beyond the linear support require either a justified direct bound on the **conditional expectation of the whole floored factor**, a valid compensation/normalization, or a different test. Naming the rule “valid” and killing its wealth after the tail is not enough.

### 3.4 Explicit zero-mean counterexample to `1/M + P(gap)`

**Independent counterexample; not an estimate of the frequency of real LP tails.**

Take iid scores, `kappa=200`, `M=20`, and:

| Score | Probability | Floored multiplicative factor |
|---|---|---|
| `+0.0005` = +0.05% | 0.999 | 1.1 |
| `-0.4995` = -49.95% | 0.001 | 0 |

The score has exactly zero mean:

```text
0.999*0.0005 + 0.001*(-0.4995) = 0.
```

But the expected floored factor is `1.0989`, not 1. With no tail, wealth first reaches the cap in 32 epochs: `1.1^31 < 20 < 1.1^32`. A tail before then kills wealth permanently. Consequently:

```text
P(promotion by epoch 32) = 0.999^32 = 96.8491%
P(any gap by epoch 32) = 1 - 0.999^32 = 3.1509%
1/M + P(any gap by epoch 32) = 8.1509%.
```

The naive additive bound fails dramatically even with independent, zero-conditional-mean scores. Conditioning on “no gap” selects the profitable part of the distribution; it does not restore the original null.

The later replay already withdraws the additive claim (`research/CANARY_JUDGE_REPLAY.md:103`), correcting its earlier statement at `research/CANARY_JUDGE_REPLAY.md:45`. The counterexample here supplies a fully specified, analytically checkable adversary independent of that bootstrap.

### 3.5 What a valid tail allowance would require

**Independent conditional formulation of the finite-horizon correction.**

Suppose the raw conditional no-edge null holds, active bets have `kappa_t>0`, and before each epoch a justified finite predictable allowance satisfies:

```text
d_t >= kappa_t * E[(-x_t - 1/kappa_t)^+ | F_(t-1)].
A_0 = 1;  A_t = product_(i<=t)(1 + d_i).
```

For a skipped bet with `kappa_t=0`, set its allowance to zero; no reciprocal is needed.

Then `W_t/A_t` is a nonnegative supermartingale. A valid anytime boundary is:

```text
W_t >= A_t / alpha.
```

For a fixed horizon `n`, if a known **uniform conditional** allowance `d_t<=delta` applies, this implies:

```text
P_H0(max_(t<=n) W_t >= M)
  <= min(1, (1 + delta)^n / M).
```

This is not an unqualified lifetime `1/M` guarantee. At fixed positive `delta`, the constant-threshold bound becomes vacuous as the horizon grows. The `delta` obtained from an unconditional sample/bootstrap average is not automatically a bound on conditional future tail corrections for an adaptive live strategy.

The repo's iid bootstrap version and formula are at `research/lab/real/pools/theory.py:13–20`, `research/lab/real/pools/theory.py:33–57`; the reported empirical checks are at `research/CANARY_JUDGE_REPLAY.md:103`. They calibrate that model, not an unknown live predictable allowance. Changing the evidence normalization also does not automatically restore a physical P&L identity: evidence and capital accounting must be analyzed separately.

### 3.6 Dependence, selection, retries, and lifetime multiplicity

**Dependence:** serial dependence and adaptive policy choice are compatible with the single-test theorem only while its conditional assumptions remain valid. Correlated pools or candidates do not supply independent confirmations. The question is not “are returns autocorrelated?” but “is the required conditional score inequality true under this observation and betting scheme?” [S1], [S2]

**Selection:** a fixed convex mixture of valid test processes remains valid. A predictable choice of the next bet can be valid. Taking the largest result after trying many bet sizes, parameter versions, start dates, pools, benchmarks, or clocks on the same history is not free. SAVI explicitly identifies this as **e-hacking** ([S1], section 6.4).

**Retries and registrations:** a per-attempt `1/M` bound is not a protocol-lifetime probability. Even under valid per-test assumptions, the union bound for `K` null attempts gives only:

```text
P(any false crossing) <= min(1, K/M).
```

No independence is needed for this bound. If crossing events happened to be independent, their probability would be `1-(1-1/M)^K`, but independence must not be presumed.

For example, 5 candidates in each of 6 pools is 30 attempts. `M=50` gives a generic family-wise upper bound of **60%**, not 2%. The empirically smaller observed rate is useful but does not replace the analytic family-wise statement, nor count future retries and strategy versions.

A defensible family-wise claim can assign attempt budgets `alpha_j` **before each attempt**, conditionally valid given prior history, with `sum_j alpha_j <= alpha`, and require that attempt's evidence to reach `1/alpha_j`. Include fresh registrations, policy versions, resumed/reset runs, pools, and optional parallel testing. Equal budgets across 30 attempts with overall `alpha=5%` require threshold **600**, not 50. This controls false null rejections, still not future malicious behavior.

**Additional qualifying epochs:** requiring seven gate-passing epochs after a crossing is a subset of the crossing event and cannot increase that event's probability under a valid test. It does not automatically change the bound to `(1/M)^7`. That stronger claim would need separately valid conditional confirmations and an explicit combination rule. Sticky/capped wealth is not a sequence of fresh independent tests. Older wording uses a consecutive-cap gate (`UHI11_CANARY_IDEA.md:21`, `UHI11_CANARY_IDEA.md:70`); the latest pipeline uses seven qualifying epochs (`research/CANARY_RESEARCH_ROUND2.md:192`).

**FDR is different:** e-BH can control the expected false-discovery proportion under arbitrary dependence when its inputs and procedure meet its assumptions ([S3], section 5). That is not the probability of **any ever** bad incumbent, nor loss severity or the safety of the single selected winner. A family-wise or explicitly risk-weighted objective is more aligned with “cannot take over” than casually importing an FDR result.

### 3.7 An impossibility that no larger `M` fixes: sleeping malicious policies

Consider two policies:

```text
Honest: execute a profitable allowed policy before and after promotion.
Sleeping malicious: execute exactly the same policy until promotion,
                    then use every newly granted risky action/exposure.
```

Their observable pre-promotion histories are identical. Any promotion rule using only that history has the same promotion probability for both. The malicious policy may have **genuine positive edge before promotion**, so it is not covered by a no-edge null in the first place.

The root idea already acknowledges indistinguishability until a rug (`UHI11_CANARY_IDEA.md:52`, `UHI11_CANARY_IDEA.md:60`). The safe conclusion is that future damage must be constrained by **persistent authority, allocation, inventory, leakage, aggregate exposure, and collateral limits**. Statistical reputation can influence how much controlled risk is offered; it cannot justify removing those controls.

Code/strategy identity is not enough: a fixed signed-intent executor can choose different future intents. A new key or unchanged code cannot certify future intent. Conversely, a strategy being economically good does not make it immune to operator compromise or changed incentives.

### 3.8 Trust speed is a trade-off, not a universal timing theorem

For small admissible bets and approximately stable score moments:

```text
E[log(1+kappa*x)] approx kappa*mu - (kappa^2/2)*E[x^2].
For small mu: kappa* approx mu/sigma^2,
             growth approx mu^2/(2*sigma^2).
Epochs to threshold approx 2*log(M) / IR_epoch^2.
```

With daily epochs and `IR_year=sqrt(365)*IR_day`, the `M=20` coefficient is approximately `2187/IR_year^2` days. This explains the project heuristic (`research/CANARY_JUDGE_REPLAY.md:35`; `research/CANARY_MATHS.md:16`), but relies on a small-bet/moment approximation. It is not a general lower bound for every conceivable testing rule, and it does not guarantee finite promotion time under tails, regime shifts, or a constrained bet size.

The latest observed pipeline promotes late, around day 160 for its selected configuration (`research/CANARY_RESEARCH_ROUND2.md:192`). A fair concept claim is **slow to establish evidence, able to reduce allocations at valid checkpoints**—not a guaranteed calendar speed for either promotion or emergency loss prevention.

## 4. Loss containment and fees: what the algebra does and does not prove

### 4.1 Exact fixed-exposure scored-P&L identity

**Independent derivation.** Fix `kappa>0`, `w0`, `M`, `W_0=1`, and a fixed reference notional `N0`. Use exactly the exposure `q_t=w0*W_(t-1)` in that notional convention. Define:

```text
S_T = sum_(t<=T) w0*W_(t-1)*x_t
D_t = W_(t-1)*kappa*(-x_t - 1/kappa)^+
C_t = (W_(t-1)*(1+kappa*x_t)^+ - M)^+.
```

`D_t` is the correction from flooring a negative factor; `C_t` is surplus discarded by the upper cap. The wealth update is exactly:

```text
W_t - W_(t-1) = kappa*W_(t-1)*x_t + D_t - C_t.
```

Therefore:

```text
S_T = (w0/kappa) * (W_T - 1 + sum C_t - sum D_t)
    >= -(w0/kappa) * (1 + sum D_t).
```

Multiplying by `N0` gives dollar **scored** P&L for the same fixed-notional experiment. Before any cap or floor correction, this reduces to the older conservation identity. With no negative-factor overshoot, the upper cap alone does not worsen the lower floor because `C_t>=0`.

This sharp identity explains the useful part of the proposal. It does not require a statistical null. But it is not a distribution-free absolute NAV insurance theorem; the score, exposure, notional, costs, and cash-flow definitions must match it exactly. The research checker uses the exact overshoot threshold at `research/lab/real/pools/theory.py:5–12`, `research/lab/real/pools/theory.py:26–31`.

### 4.2 Arbitrarily smaller, time-varying allocations do not preserve that floor

**Independent two-epoch counterexample.** Set `w0=1%`, `kappa=200`, any cap `M>=2`:

| Epoch | Starting `W` | Score `x_t` | Allowed maximum `w0*W` | Actual `q_t` | Scored contribution, bp of fixed reference NAV |
|---|---|---|---|---|---|
| 1 | 1 | +0.5% | 1% | 0.1% | +0.05 bp |
| 2 | 2 | -0.5% | 2% | 2% | -1.00 bp |

Wealth goes `1 -> 2 -> 0`, with **no negative-factor overshoot**. Every actual allocation satisfies `q_t <= w0*W_(t-1)`. Yet:

```text
sum q_t*x_t = -0.95 bp,
while -w0/kappa = -0.50 bp.
```

The rule has credited a full-sized favorable score into wealth while actual capital captured only a small portion of its gain, then allowed larger capital to bear the loss. “Each weight is smaller” is not a proof about the signed cumulative P&L.

This is a counterexample to extending the algebra under **arbitrary variable allocation**, not a claim that this particular path has occurred in the implementation. A changing stress cap, changing range/risk profile, incumbent-residual allocation, or candidate normalization requires its own accounting analysis.

Other changes that invalidate a direct transfer of the identity include:

- time-varying `kappa` or restarting wealth without carrying the loss ledger;
- using current NAV as each epoch's dollar notional rather than fixed `N0`;
- deposits, withdrawals, leverage, or financing flows;
- rebalance/keeper/hedge/performance fees omitted from the score;
- switching from hedged scores to raw returns; and
- fee accounting based on a different benchmark or share index.

A sum of epoch contributions in NAV fractions is also not automatically a bound on compounded terminal relative NAV. State the unit and cash-flow convention before using “lifetime.”

**Minimal repair:** keep evidence separate, and account discovery spending/losses from the actual dollar exposures and complete cash flows. Alternatively, derive a new coupled exposure/evidence rule and prove that rule. Do not retain the old floor as a marketing claim while assuming that every extra cap is algebraically harmless.

### 4.3 Small allocations bound a single isolated loss only under physical assumptions

For an actually isolated, unleveraged sleeve with no liabilities spilling into other balances, invested amount `A_i`, and nonnegative recoverable assets, a total loss of that investment is at most `A_i`. This is a physical exposure statement, not a Ville result.

For a specified raw-loss scenario `z`, if sleeve loss fraction is `ell_i_raw(z)` and actual allocation is `q_i`, its contribution to pre-event NAV loss is:

```text
q_i * ell_i_raw(z).
```

An isolated 1% trial can then lose at most its actual 1% investment in that simple model. It does **not** follow that the whole vault cannot lose more than 1%, since the incumbent and other sleeves are also invested. It also does not imply the far smaller scored floor `w0/kappa`.

The replay's expression `w0*M*abs(x)` (`research/CANARY_JUDGE_REPLAY.md:105`) can cap a **weighted score shortfall** when `x` is the score. To call it an absolute NAV bound, substitute a justified raw loss per invested dollar and include all liabilities/costs. Hedged excess can be more negative than raw own loss, or smaller despite large raw loss; it is not the same object.

Per-event and lifetime budgets also differ. Repeating fresh small trials, resetting wealth, replenishing a damaged sleeve, or promoting and replacing incumbents can accumulate arbitrarily large total losses unless there is an aggregate discovery/loss budget and an explicit replenishment policy. Per-attempt protection cannot be relabeled protocol-lifetime protection.

### 4.4 Stress caps are conditional scenario limits, not jump-proof insurance

The proposed cap uses principal-only loss after subtracting a fixed checkpoint delta, for an up/down stress move (`research/CANARY_JUDGE_REPLAY.md:145–163`). It is useful for measuring short-gamma/hedged risk. It does not by itself cap raw investor drawdown or cover every basis, asset, price-path, latency, or fee-loss event.

**Independent raw-versus-hedged example:** an ideal full-range LP, initially at an accurate price with no fees, has value proportional to `sqrt(P)`. After a 20% price fall:

```text
raw return = sqrt(0.8)-1 = -10.5573%
initial delta fraction = 0.5
fixed-delta-adjusted return = raw return - 0.5*(-20%) = -0.5573%.
```

A cap calibrated to the latter does not promise the former is small. The LVR literature explicitly distinguishes the market-risk component from fees-minus-LVR ([S4], sections 3.1, 4, and 7.1).

Further qualifications:

- The own hedged principal loss may conservatively bound excess loss against an ideal passive full-range principal benchmark under the same scenario. That does not establish a raw NAV bound or a bound against any actively changing, fee-rich best-of-three benchmark.
- A 20% stress is a **chosen scenario**, not an almost-sure maximum. The local history itself includes larger ETH 24-hour moves; LINK and other higher-volatility pairs were not measured for the suggested 30% stress (`research/CANARY_RESEARCH_ROUND2.md:151`).
- Multiple candidates can lose in the same jump. Sum their losses under a joint scenario; do not assume diversified discovery losses because keys or sleeves are distinct.
- Freed candidate weight goes to the incumbent in the proposed design (`research/CANARY_JUDGE_REPLAY.md:149`). This reduces total risk only if the incumbent/reserve is appropriately safer under the same scenario.
- A cap evaluated at allocation time can drift as NAV, prices, positions, and asset basis change. A no-new-allocation rule is not a guarantee that an existing exposure is currently under cap.
- If a stress denominator is close to zero, it is not a reason to grant unbounded allocation. Independent absolute and percentage caps remain necessary.

### 4.5 The evidence threshold should not also dictate physical exposure

With `w0=1%`, coupling maximum physical allocation to `w0*M` gives:

| `M` | Nominal maximum allocation before other caps |
|---|---|
| 20 | 20% of NAV |
| 50 | 50% |
| 100 | 100% |
| 600 | 600%, impossible for an unleveraged single-NAV allocation |

Increasing `M` to improve statistical or family-wise assurance simultaneously enlarges the advertised physical ceiling. With several candidates, the nominal weights can exceed total capital much earlier. Capping/normalizing them is necessary, but then section 4.2 applies.

Use a statistical threshold determined by the false-discovery objective and a **separate physical risk ceiling** determined by depositor tolerance, asset profile, liquidation conditions, and collateral. There is no reason better evidence should automatically imply larger-than-allowed tail exposure.

### 4.6 Performance-fee identities need their own qualification

The older luck-fee result requires a specific high-water mark, constant notional, valid null, and a direct relationship between cumulative scored gain and uncapped wealth (`research/CANARY_PROOFS.md:15–18`). The precise logarithmic result is for an **actually capped fee base**. If `U` is a valid unit-started test supermartingale and `A=w0*N0/kappa`, then integrating the Ville tail from 1 to `M` gives:

```text
E[phi*A*(min(sup_t U_t, M)-1)^+] <= phi*A*log(M).
```

It also bounds a fee based only on exactly coupled gains strictly **before the first threshold-crossing epoch**, since the observed wealth high-water mark then remains below `M`. A fee on the crossing epoch's uncapped positive overshoot is not covered just by saying “before promotion.” The proposal's qualifying/notice period can also extend fee accrual well beyond that first crossing.

It cannot simply be transferred to every current fee design:

- The exact capped identity contains `sum C_t`: the first crossing can already discard positive overshoot, and while `W` is capped, scored gains can keep accumulating. Capped wealth alone no longer reconstructs cumulative scored gains or fees.
- Flooring introduces `sum D_t`; a valid score-null test is not automatic in the presence of those tails.
- A variable allocation, changing NAV, or share-based high-water mark needs an actual-dollar/share ledger, not the fixed-notional identity.
- Repeated registrations, resets, fee crystallizations, or withdrawing gains before a later loss need explicit carry-forward/clawback treatment. They are not automatically bounded by one attempt's `ln M` formula.
- A hedge-adjusted excess fee may reward modeled skill while the unhedged depositor loses relative to passive. That can be a disclosed product choice, but not “paid only from investor benefit” without evidence of actual hedge/net economic benefit.

At concept level, state separately the fee base, crystallization rule, funding, loss carry-forward, benchmark, and recoverable clawback. A bond or high-water mark is not an automatic refund of all fees after every later loss.

## 5. Promotion should retain graduated physical constraints

### 5.1 A coherent ongoing-risk envelope

The latest proposal openly identifies the post-promotion gap (`research/CANARY_RESEARCH_ROUND2.md:203`). The minimum conceptual improvement is **not** a better reputation score; it is to keep the same kind of physical restriction on an incumbent after re-keying authority.

Let `N_t` be current pool economic NAV in a stated numeraire, and let a predeclared set of joint scenarios include market moves, token basis/depegs, adverse execution, and delayed intervention. A conservative per-event risk condition could be:

```text
For every modeled scenario z:
  sum_i q_i,t * ell_i,t_raw(z) + exit/operation_cost_fraction(z)
    <= B_pool,t.
```

**Include the incumbent**, correlated candidate families, and any hedge/collateral positions. Avoid relying on gains in one failing asset to offset losses elsewhere unless those gains are actually realizable in the same scenario. This is a scenario-conditioned allocation policy, not an absolute bound for events outside its stated set.

Each sleeve should simultaneously respect:

- an absolute invested-dollar ceiling and a fraction-of-current-NAV ceiling;
- a scenario-loss budget using the investor's raw-economic objective;
- an allowed asset/inventory/range and action-leakage envelope;
- an aggregate pool/asset/family limit; and
- a collateral-coverage ceiling **only for explicitly covered liabilities**, if compensation is claimed.

Evidence may choose an allocation **within** these limits. Evidence must not override them. Risk increases can be gradual and noticed; decreases or authority restriction should not require a successful new statistical test.

Morpho is a useful **design analogy**, not proof of Canary: its documentation separates risk curation from allocation, uses hierarchical absolute/relative caps, delays cap increases, and permits immediate reductions [S9], [S10]. It also explicitly warns that allocation-time caps can later be exceeded and that zero caps do not remove existing exposure. Borrow the separation of concerns without pretending an allocation guard is continuous liquidation.

### 5.2 Graduated stages without an uncapped graduation cliff

| Stage | Defensible role for evidence | Physical restrictions that remain |
|---|---|---|
| Shadow / configuration exploration | Screen hypotheses and measurement assumptions without depositor trial exposure. Hypothetical execution is not identical to a live self-impacting test. | No automatic capital claim from a counterfactual history; explicit rules for when a live test begins. |
| Small live trial | Gather evidence with a disclosed discovery budget. | Per-sleeve and aggregate dollar/NAV limits, allowed actions/inventory, raw stress scenarios, and latency-aware containment. |
| Qualified trial | Increase exposure gradually if evidence and economic objective pass. | Same risk envelope, covered-liability collateral updated to current exposure, explicit growth ceilings. |
| Promoted incumbent | Re-key operational authority within an approved profile. | **Persistent** stress, dollar, percentage, aggregate, inventory, and leakage restrictions; no removal merely because `W=M`. |
| Material strategy/profile change | Treat historical evidence as historical; specify what a new hypothesis may inherit and charge any new test to the experiment budget. | A larger risk profile requires its own authorized increase, notice, and available capacity/collateral—not an evidence reset that erases losses. |

The exact numbers are depositor/product choices. The invariants matter more than choosing an unvalidated “safe” percentage. If the product intentionally permits higher-risk incumbents, say so and disclose that promotion is not the end of risk controls.

Two share classes/deployments do not manufacture a hedge. A hedged-judged class needs either a feasible funded hedge with complete costs/liabilities measured, or explicit disclosure that its score removes exposure analytically while its holders still bear it. Late Round 3 discusses but does not demonstrate the former (`research/CANARY_RESEARCH_ROUND2.md:194–199`). A spot-only inventory rebalance is not generally a dynamic short hedge.

### 5.3 Notice and opt-out are rights, not automatic risk containment

Notice is valuable if users can observe the change and redeem through a usable path before authority/exposure expands. But:

- users may elect to stay or may not act;
- congestion or outages can delay a transaction;
- current inventory can change or lose value during the notice period;
- re-keying transfers behavior control even if no LP liquidity moves; and
- a curator that was safe during qualification can change incentives afterward.

State conditional timing assumptions and size retained exposure for the notice/intervention interval. Do not claim that an opt-out window makes the remaining incumbent allocation small or jump-proof.

### 5.4 Bonds: compensation requires a defined, funded liability

The root proposal's heuristic `bond >= w_max*NAV*loss_limit*n` (`UHI11_CANARY_IDEA.md:34`) assumes the relevant covered loss per interval and number of damaging intervals are bounded. It is not an insurance theorem for oracle errors, jumps, aggregate losses, or the promoted incumbent. Its loss-limit symbol also should not be conflated with the betting fraction `lambda` used elsewhere.

A compensation claim needs all of the following specified:

1. **Covered liability:** malicious action leakage, benchmark underperformance, raw drawdown, paid fees, or some other precisely measured loss? Legitimate market losses and deliberate damage need not be the same insured event.
2. **Effective collateral:** externally funded, liquid assets with stress haircuts for price/basis risk, less senior claims and settlement costs. A token whose value falls with the damaged pool is not dollar-for-dollar protection. Collateral denominated in the victim's own claims can be circular.
3. **Current exposure:** coverage calculated against current AUM and authorized allocation, not only registration-day NAV. New deposits or promotion can dilute a fixed bond's coverage immediately.
4. **Availability and lock duration:** collateral stays locked through the relevant action, delayed detection, exit/claim settlement, and any clawback horizon; it is not withdrawable immediately after passing the test.
5. **Claim priority and restitution:** slashed proceeds must actually reach affected depositors under an explicit allocation rule. Slashing to a protocol treasury is a penalty, not automatically depositor insurance.
6. **Shared claims/depletion:** no double counting one bond across correlated sleeves/pools; losses reduce available coverage, and continuing exposure must respond to depletion.

For a deliberately simplified fully covered loss `L_covered` and available, enforceably payable collateral `H`, the uninsured amount is `(L_covered-H)^+`. This identity is conditional on actual restitution and availability; it says nothing about uncovered market loss.

Bond incentives are likewise not proof that an attacker will never act: outside positions, fees, or other benefits may exceed a slash. A sleeping malicious curator can earn honest profits before an attack. Canary should claim **bounded covered restitution, if established**, rather than elimination of malicious incentives.

## 6. Oracles, valuation semantics, and exits

### 6.1 What the primary Chainlink documentation actually promises

Official documentation at the pinned 2026-11-18 repository snapshot says [S5], [S7], [S8]:

- Data Feeds are **not streaming data**. Deviation and heartbeat trigger updates.
- Reaching the heartbeat initiates a round; congestion and network conditions can delay onchain arrival (`src/content/data-feeds/overview.mdx:162–170` in [S5]).
- Consumers must check `updatedAt`/timestamps against their own acceptable age, detect unreasonable answers, and choose an alternate mode when data is unsuitable (`src/content/data-feeds/overview.mdx:150–172` in [S5]).
- Wrapped assets and networks can have different configurations; composing feeds introduces error (`src/content/data-feeds/overview.mdx:172` in [S5]).
- Underlying-asset feeds report the underlying market price, not necessarily a distressed wrapper/bridge token's price (`src/content/data-feeds/selecting-data-feeds.mdx:251–263` in [S8]).
- Feed availability/composition can change, and data/chain/provider risks remain the consumer's responsibility (`src/content/data-feeds/selecting-data-feeds.mdx:11`, `src/content/data-feeds/selecting-data-feeds.mdx:233–241`, `src/content/data-feeds/selecting-data-feeds.mdx:314–320` in [S8]).
- `latestRoundData()` exposes an answer and `updatedAt`; `answeredInRound` is now documented as **deprecated** (`src/content/data-feeds/api-reference.mdx:89–111` in [S7]). Repeating an older `answeredInRound` check is not a substitute for an explicit freshness/asset-quality policy.
- On an L2, sequencer downtime/recovery is another availability/fairness condition; supported uptime feeds and a post-recovery grace period are network-specific (`src/content/data-feeds/l2-sequencer-feeds.mdx:10–23`, `src/content/data-feeds/l2-sequencer-feeds.mdx:167–175` in [S8]). The current document says no expansion of these uptime feeds to additional networks.

These statements directly rule out treating “0.5% deviation / 1h heartbeat” as a deterministic one-hour stale-price bound, a sub-0.5% price-error bound, or a guaranteed scoring cadence.

### 6.2 Fresh feed metadata, with explicit limits on the evidence

The public feed directory [S11] was successfully fetched on **2026-11-19**. The following are the selected Ethereum-mainnet metadata records; thresholds are percent, heartbeats are seconds. Proxy addresses make the selected records identifiable, **not recommended deployment settings**.

| Feed / selected record | Deviation | Heartbeat | Selected proxy or variant qualification |
|---|---|---|---|
| ETH/USD (`eth-usd`) | 0.5% | 3,600 = 1h | `0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419` |
| BTC/USD (`btc-usd`) | 0.5% | 3,600 = 1h | `0xF4030086522a5bEEa4988F8cA5B36dbC97BeE88c` |
| ETH/BTC (`eth-btc`) | 0.5% | 3,600 = 1h | `0xAc559F25B1619171CbC396a50854A3240b6A4e99` |
| USDC/USD (`usdc-usd`) | 0.25% | 82,800 = 23h | `0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6`; an SVR variant reports 86,400 = 24h. |
| USDT/USD (`usdt-usd`) | 0.25% | 86,400 = 24h | `0x3E7d1eAB13ad0104d2750B8863b489D65364e32D` |
| DAI/USD (`dai-usd`) | 0.25% | 3,600 = 1h | `0xAed0c38402a5d19df6E4c03F4E2DceD6e29c1ee9` |
| WBTC/BTC (`wbtc-btc`) | 0.5% | 86,400 = 24h | `0xfdFD9C85aD200c506Cf9e21F1FD8dd01932FBB23` |
| cbBTC/USD (`cbbtc-usd`) | 2% | 86,400 = 24h | `0x2665701293fCbEB223D11A08D826563EDcCE423A` |
| LINK/USD (`link-usd`) | 0.5% | 3,600 = 1h | `0x2c1d072e956AFFC0D435Cb7AC38EF18d24d9127c`; listed SVR variants use 1%/1h. |
| UNI/USD (`uni-usd`) | 1% | 3,600 = 1h | `0x553303d460EE0afB37EdFf9bE42922D8FF63220e` |
| LINK/ETH (`link-eth`) | 1% | 21,600 = 6h | `0xDC530D9457755926550b59e8ECcdaE7624181557` |
| UNI/ETH (`uni-eth`) | 2% | 86,400 = 24h | `0xD6aA3D25116d8dA79Ea0246c4826EB951872e02e` |

The directory is mutable configuration metadata. It is not an SLA, an independently observed onchain round history, or proof that a feed currently satisfies Canary's latency/accuracy needs. The public documentation routes tried during research returned HTTP 404, so official GitHub documentation was used. Individual public feed pages returned HTTP 429; the directory supplied metadata, **not a live freshness check**. No live onchain availability conclusion is made here.

### 6.3 Correct pair pricing includes stablecoin and wrapper basis

For token 0 and token 1 USD prices, the human-unit reference should be:

```text
R_(token1 per token0) = P_(token0/USD) / P_(token1/USD).
```

With token decimals `d0,d1`, raw-unit pool price is:

```text
R_raw = R_human * 10^(d1-d0).
sqrtPriceX96 approx sqrt(R_raw) * 2^96.
```

Feed-answer decimals are a **separate** normalization. Token ordering can invert the desired ratio. Each component needs its own answer-quality, freshness, and source-identity check. Two feeds can update asynchronously; a fresh numerator does not freshen a stale denominator.

Consequences for the project's pair map (`research/CANARY_RESEARCH_ROUND2.md:96–122`):

- **ETH/stablecoin:** substituting ETH/USD and “stable leg = 1” leaves stablecoin depeg/basis risk outside scoring, fee, and NAV assumptions. USDC/USDT equal to 1 is a modeling assumption, not oracle-free dollar accounting.
- **WBTC or cbBTC/stablecoin:** substituting BTC/USD improves underlying-price granularity but does not measure the actual wrapped asset's basis. A fresh BTC quote can coexist with wrapper distress. WBTC/BTC composition introduces the rate leg's own 24h update configuration. cbBTC/USD's coarser metadata is not repaired simply by assuming the wrapper equals BTC.
- **ETH/WBTC:** ETH/BTC does not include WBTC/BTC basis. The asset identity remains economically material.
- **ETH/LINK or ETH/UNI:** a ratio of USD feeds can avoid the coarse direct pair configuration, but requires both timestamps and correct normalization. “Effective resolution around 1%” is a heuristic about triggers, not a rigorous bound on composite error.

For illustration only, if **independently justified contemporaneous error bounds** were `epsilon0,epsilon1<1`, pair uncertainty would satisfy:

```text
(1-epsilon0)/(1+epsilon1)
  <= R_true/R_reported
  <= (1+epsilon0)/(1-epsilon1).
```

Feed deviation triggers do not automatically provide those error bounds, especially during reporting delays, jumps, basis changes, or venue disruption. Applying that algebra with unjustified epsilons would create a false guarantee.

### 6.4 Reference modes and checkpoint timing affect the statistical experiment

The root idea proposes Normal / Degraded / Frozen modes (`UHI11_CANARY_IDEA.md:43`). At concept level, explicitly assign each action to a mode:

- With acceptable references, ordinary scoring and allowed actions may proceed within persistent physical limits.
- With stale, invalid, missing, or materially conflicting references, do not award fresh evidence, crystallize uncertain valuation-dependent fees, or authorize new risk on a supposedly trustworthy mark. Define how the skipped interval and eventual catch-up are accounted for; skipping bad observations must not select only favorable score periods.
- Keep a genuinely reference-independent pro-rata in-kind exit available when the underlying transaction path is usable. Freezing risky actions need not freeze withdrawals, but that property must follow from the exit/accounting design.
- Do not silently replace a rejected independent reference with the pool's manipulable spot and preserve the original score interpretation.

Two sources provide a disagreement detector, not an honest majority. A “median” of Chainlink and one pool TWAP has no two-out-of-three robustness; any averaging/tie rule needs explicit failure assumptions. A TWAP adds lag and can be economically manipulated. The replay's estimated push costs are model-dependent illustrations, not lower bounds for all pools or attackers (`research/CANARY_JUDGE_REPLAY.md:48–51`).

Checkpoint selection matters too. The local feed judge simulates rounds independent of swaps, then checkpoints on a swap or delayed poke (`research/CANARY_JUDGE_REPLAY.md:83–96`; `research/CANARY_RESEARCH_ROUND2.md:80–94`). A feed round is not an immediate score checkpoint. Delays, empty markets, fee-budget gates, and keeper funding change the scored intervals, fixed-delta errors, and observation process. The conditional null must apply to that actual clock; optional-stopping validity is not permission to construct biased scores by selectively omitting intervals.

A heartbeat, a 5-minute target poke, or a 6-hour backstop is not a guaranteed intervention deadline during congestion/outage. Empirically good rank agreement is valuable measurement evidence but does not prove the score is unbiased for every allowed inventory path or oracle failure. LVR's frictionless decomposition also does not remove the practical cost of frequent hedge/measurement operations [S4].

### 6.5 Virtual restored-reference value is not actual current inventory

This distinction is directly material to scoring and withdrawal claims, not a Solidity audit.

For an ideal concentrated-liquidity principal position, let `a,b` be square-root range bounds, `L` its liquidity, and:

```text
u(P) = clip(sqrt(P), a, b)
token0(P) = L * (1/u(P) - 1/b)
token1(P) = L * (u(P) - a).
```

There are two different valuations:

```text
V_R     = token0(R)*R + token1(R)
          hypothetical principal after pool restoration to reference R

A_(S;R) = token0(S)*R + token1(S)
          actual current-pool inventory at S, marked at reference R.
```

`canary/src/CanaryMath.sol:19–36` explicitly describes the first: the position's value **if arbitrage restored the pool price to R**. That is a coherent virtual scoring convention, but not a direct query for current removable inventory.

**Independent numerical example:** `L=1`, square-root range `[0.8,1.25]`, reference `R=1`, current pool price `S=0.64`:

| Quantity | Token 0 | Token 1 | Value marked at `R=1` |
|---|---|---|---|
| Restored-reference virtual principal | 0.20 | 0.20 | 0.40 |
| Actual current-pool principal | 0.45 | 0 | 0.45 |

Actual in-kind removal returns the current composition, not the virtual `0.20/0.20` basket. Uniswap v4's pinned primary source computes liquidity-change token deltas from current `slot0` tick/square-root price ([S6], `Pool.sol:206–236`).

There is a useful but limited mathematical fact. For fixed reference `R`, define:

```text
f_R(u) = L * [(1/u - 1/b)*R + (u-a)],  a<=u<=b.
f_R'(u) = L * (1 - R/u^2).
```

Its minimum occurs at clipped `sqrt(R)`. Therefore, in this ideal fixed-principal model:

```text
A_(S;R) >= V_R.
```

That makes the restored-reference principal a lower valuation than actual inventory marked at an **accurate, realizable reference** in this model. It does not establish:

- obtainable cash proceeds or a guaranteed conversion at `R`;
- full NAV including idle assets, fee balances, accrued fees/claims, and liabilities;
- fairness of shares minted/redeemed across differing conventions;
- a bound on actual before/after value change merely by comparing two lower-bound valuations; or
- protection against a bad reference, wrapper depeg, token failure, execution cost, or delayed exit.

The measurement/fee ledger and economic/share ledger must not quietly switch between `V_R`, actual inventory marked at `R`, and actual cash realized at an executable price. If the product intentionally scores a virtual restored-price world, label it as such and validate its relationship to the investor objective.

### 6.6 In-kind exit: a meaningful conditional promise

Uniswap v4 separates liquidity modification, accrued-fee/principal deltas, and token settlement. In the pinned source [S6]:

- `Pool.sol:206–236` uses the current pool state for principal amounts;
- `PoolManager.sol:145–183` invokes liquidity hooks and accounts principal, fee, and possible hook deltas;
- `PoolManager.sol:104–114` requires net deltas to be settled at the end of an unlock; and
- `PoolManager.sol:291–296` transfers tokens through `take`.

This supports the **mechanics** of removing principal and taking owed tokens without a forced swap. It does not prove Canary's whole withdrawal path, every token's behavior, or universal transaction availability.

A conceptually defensible promise is:

> Users can request a pro-rata distribution of the assets actually recoverable by the pool without a price-oracle-dependent conversion, conditional on chain execution, available hook/settlement paths, valid share accounting, and transferable underlying tokens.

“Oracle-free” here can mean no external price quote is needed to divide token quantities. It does not mean current pool state is ignored, prior share issuance was fairly priced, or no stale measurement can affect accrued fee liabilities.

State the conditions explicitly: gas/execution capacity for all positions, hook/accounting completion, token pause/blacklist/transfer behavior, current claims and reserves, and chain/L2 availability. These are concept assumptions to validate, not findings of a code exploit. A dead-man fallback can remove dependence on a cooperative curator; it cannot remove network or token dependencies.

An in-kind exit avoids compulsory conversion at a manipulated spot or unreliable reference. It still gives the user a possibly changed, depegged, or depreciated basket. It cannot restore losses already suffered, nor guarantee the user can sell that basket at the reference.

## 7. Safe claim / overclaim / evidence needed

| Safe claim | Overclaim | Evidence needed |
|---|---|---|
| For one valid conditional-null test, threshold `M` gives anytime crossing probability at most `1/M`. | “A bad strategy has at most `1/M` chance of taking over,” without defining bad, the null, or the test family. | A precise score/null/filtration statement; admissible factor proof; counting and budgeting all attempts. |
| Arbitrary dependence is allowed when the conditional test assumptions hold. | “Autocorrelation does not matter, so historical mean-zero bootstraps validate live promotion.” | Validate the actual observation clock and conditional score model; dependence-aware empirical stress tests, not just mean removal. |
| Stops reduce some losses after detection and executable intervention. | “Set b equal to the stop, therefore epoch losses are bounded by b.” | A genuine ex-ante score support argument or explicitly modeled tail allowance and latency assumptions; jump/guard-blocked scenarios. |
| Flooring keeps numerical wealth nonnegative. | “Flooring negative factors preserves a test supermartingale under a mean-zero score.” | Direct conditional factor expectation control or priced tail normalization. |
| A qualifying-epoch gate can restrict the crossing set. | “Seven cap epochs multiply safety into `(1/M)^7`.” | A distinct conditional confirmation/combination theorem if that stronger probability is desired. |
| Historical evidence can justify controlled exposure within a risk profile. | “Promotion certifies the curator will remain honest or profitable.” | No finite pre-promotion experiment can establish that universally; retain physical limits and test sleeping malicious policies. |
| At fixed notional and exact coupled exposure, scored P&L satisfies the identity in section 4.1. | “Any smaller stress-capped allocation retains the same lifetime dollar-loss floor.” | An actual-exposure/cash-flow accounting proof, including normalization, cap/floor terms, resets, fees, and AUM changes. |
| A small isolated unleveraged investment bounds that investment's loss under stated liability assumptions. | “A bad or malicious strategy can only cost its initial 1% sleeve forever.” | Actual current exposure, no liability spillover, aggregate/retrial budgets, and persistent incumbent restrictions. |
| A raw-loss scenario cap can limit modeled event contribution. | “A 20% hedged principal stress cap bounds all depositor NAV losses.” | Raw-economic scenario set, basis/latency/cost coverage, aggregate losses and tail scenarios outside the replay. |
| Candidate risk can be kept below a discovery budget. | “The promoted incumbent is protected by the candidate cap and notice period.” | The same persistent physical envelope for the incumbent; conditional opt-out timing and stress through the notice interval. |
| Hedged scores can measure a residual component of LP performance. | “Hedged winners make unhedged depositors richer; the dual gate guarantees that.” | Held-out raw net outcomes against the right benchmark, or an actually feasible funded hedge with full costs/liabilities. |
| A specific feed has documented update triggers. | “A 1h heartbeat means the mark is never more than 1h old and always accurate within its deviation.” | Round-history/latency and asset-quality evidence; explicit timestamp limits and outage modes. |
| Composite feeds can price the actual two assets. | “Stablecoins are USD=1; BTC/USD is an adequate cbBTC/WBTC price in every state.” | Stablecoin/wrapper basis references or disclosed exclusions plus adverse-basis scenarios and exposure limits. |
| In the ideal principal model, actual inventory marked at accurate `R` is at least virtual restored-reference value. | “Virtual reference holdings are the tokens withdrawn, or lower-bound marks prove fair shares/realized NAV.” | Reconciliation of current LP inventory, virtual scores, fees/idle balances/liabilities, actual settlements and share conventions. |
| Pro-rata in-kind exit can avoid an oracle-priced forced swap. | “Depositors can always exit at preserved value regardless of chain, hook, or token state.” | Conditional exit-path and availability evidence; loss and timing disclosures. |
| An enforceably payable, liquid bond can compensate a defined covered loss up to available collateral. | “Slashing automatically insures depositors against every rug, oracle failure, and market loss.” | Covered-liability definition, current-AUM stressed coverage, lock horizon, claim priority, restitution, and no double pledge. |
| The logarithmic luck-fee bound holds for its explicitly capped fee base under a valid null and exact accounting. | “Every current capped/reset fee scheme inherits the same logarithmic lifetime fee bound.” | A fee-specific theorem using actual dollar/share accounting and explicit crossing-overshoot, cap-surplus, tail, reset, and clawback treatment. |

## 8. Minimal empirical adversaries and validation gates

These are **concept-validation gates**, not a full implementation task list. Passing a finite sample cannot prove a universal conditional null or eliminate future tails. Where the correct conclusion is impossibility or a conditional claim, the gate should verify that the product narrows its claim accordingly.

| Minimal adversary / experiment | Necessary validation gate |
|---|---|
| **Skewed null / jump:** the exact iid counterexample in section 3.4; additional rare-tail and conditional-tail regimes; stop execution delayed or guard-blocked. | Do not label the floored mean-only rule an unconditional e-process. Either establish support/direct factor control, charge a defensible conditional tail allowance, or withdraw the `1/M` claim for that regime. Report tails without conditioning them away. |
| **Many tries:** correlated candidates, parameter searches, pools, restarts, fresh keys, and material versions run against the same history and future windows. | Show the stated per-attempt or family-wise objective over the actual registration/reset policy. Count selection and retry opportunities; seven epochs cannot substitute for this budget. |
| **Allocation/accounting:** the section 4.2 two-epoch path, changing stress caps and `kappa`, wealth caps, variable NAV, deposits/withdrawals, fee crystallization, and repeated reset gains/losses. | Reconcile actual-dollar/share scored and raw P&L, `W`, cap surplus, tail correction, and fees. Any advertised floor must follow that exact ledger or be replaced by a physical discovery budget. |
| **Sleeping malicious winner:** behave exactly like a genuine winner until promotion, then immediately maximize every permitted risky action and stop submitting helpful actions. | Pre-promotion evidence must not be credited as proof of honesty. Post-promotion authority/exposure limits must remain; quantify permitted damage and covered restitution even if no emergency actor responds promptly. |
| **Joint incumbent/candidate stress:** simultaneous same-asset losses, promoted tight-range incumbent, NAV shrinking, and trial-cap headroom sent to the incumbent. | Include the incumbent and all sleeves in the raw joint budget; report both modeled and out-of-model stress losses. Demonstrate no uncapped graduation cliff or disclose it. |
| **Economic objective:** carry fixed configurations into held-out regimes, compare against incumbent/full-range/range benchmarks, and separately measure raw, scored, and feasible hedge-net returns. | A plain depositor class needs evidence for net raw benefit under its benchmark. A skill class must disclose missing hedges or show implementable hedge economics; a prior noisy raw gate alone is insufficient. |
| **Oracle/measurement mismatch:** stale and asynchronous legs, stablecoin depeg, wrapper basis collapse, wrong orientation/decimals, reference/spot divergence, and delayed fee-gated/poked checkpoints. Include the section 6.5 valuation example and disputed thin-pool states. | Record complete score and actual-inventory ledgers. Define unsuitable-data modes, interval catch-up, basis assumptions, and acceptable latency/error; do not award evidence by selectively ignoring bad intervals or fall back to manipulable spot under the same claim. |
| **Exit without a cooperative curator:** stale/reverting reference, extreme pool price, depleted/changed inventory, unavailable normal keeper, congestion/L2 outage/recovery, and adverse token-transfer conditions. | Distinguish oracle independence from transaction liveness. A pro-rata exit must distribute actual recoverable balances when its stated dependencies are usable; otherwise disclose which condition fails, with no promise of preserved cash value. |
| **Bond/AUM shock:** promotion or a large deposit with a fixed bond, collateral price/basis haircut, two simultaneous covered claims, earlier slash depletion, and bond unlock before detection/settlement. | Covered loss must have funded, stressed, current-exposure collateral and an explicit depositor restitution path. A treasury slash or a registration-day ratio cannot be reported as current insurance. |
| **Scale and endogenous benchmarks:** increase sleeve size in thin pools; self-generated/wash fee flow; candidate liquidity dominates the range; check hypothetical-twin returns against the live intervention's own price/liquidity effects. | Demonstrate that the scored null, benchmark, fee base, and investor economics are meaningful at authorized AUM—not only in a replay treating the strategy as price-taking. Minimum activity/revenue is a useful screen, not a mathematical tail cure. |

The final row matters to the safety claim because an economically endogenous or manipulable score can violate the conditional null, not merely reduce alpha. Local evidence already records self-impact problems and size-dependent active liquidity shares (`research/CANARY_JUDGE_REPLAY.md:11`, `research/CANARY_JUDGE_REPLAY.md:60–63`). A range twin can cancel certain common fee inflation under its stated construction; it is not a universal proof that all score-manufacturing economics are removed.

## 9. Critical gaps, in priority order

1. **Define the guarantee's tested world.** The live conditional no-edge assumption is unestablished, and equality between a stop trigger and `b` is not an ex-ante support theorem. The current blanket “valid rule / 1/M” language needs the support/factor/tail and experiment-family qualifications above.
2. **Resolve evidence versus actual allocation accounting.** The scored floor and luck-fee claims cannot be presumed after variable stress caps, normalization, cap-period accrual, cash flows, and resets. Choose an actual discovery-budget ledger or prove the revised coupled accounting; keep physical and statistical thresholds distinct.
3. **Keep constraints after promotion and pick the investor objective.** The incumbent is the large uncovered exposure. Genuine hedged historical skill and a noisy raw gate are insufficient for either malicious containment or unhedged benefit. Persistent caps and an honestly labeled raw/hedge-net product are the central repair.
4. **Specify the full asset/reference and exit semantics.** Include stablecoin/wrapper basis, each feed leg's timestamp/configuration, actual versus virtual inventory, uncertain-data modes, and intervention/exit dependencies. Feed metadata and simulated checkpoints are not a live latency/availability guarantee.
5. **Define bond coverage and restitution against current AUM.** A bond is only compensation to the extent covered liabilities, liquid haircutted collateral, lock duration, priority, and payment to affected users actually line up. Growth, shared claims, and depletion must not silently invalidate coverage.
6. **Validate at the capital and measurement regime being authorized.** The activity floor, selected bootstrap, full-range-only winner labels, excluded spikes, fee/keeper sampling, and negligible-self-impact replay are useful empirical choices with limits. Validate benchmark and actual economic behavior at scaled AUM and adverse states before expanding the corresponding concept claim.

These are unresolved assumptions in the **idea's argument**, not a verdict on implementation readiness. The strongest defensible thesis is **controlled experimentation with statistically qualified historical evidence and persistent exposure limits**. The unsupported stronger thesis is **a statistical certificate that future bad or malicious strategies cannot take over or cause material depositor losses**.

## 10. Primary source register and strongest references

All online material below was accessed or rechecked on **2026-11-19**. A repository snapshot date is not asserted to be the publication date of every file within it. Dynamic documentation/feed metadata is not treated as immutable configuration or an operational warranty.

### Statistical theory

- **S1 — Ramdas, Grünwald, Vovk, and Shafer, _Game-Theoretic Statistics and Safe Anytime-Valid Inference_.** Verified arXiv **v2, 2023-06-17**: https://arxiv.org/html/2210.01948v2. Best locators: sections **2.2–2.5** for nonnegative test processes/Ville, **3.2–3.3** for mixtures/combinations, and **6.4** for e-hacking. Establishes the statistical framework and explicitly warns that optional-stopping validity does not authorize selecting the best of many tests.
- **S2 — Waudby-Smith and Ramdas, _Estimating means of bounded random variables by betting_.** Verified arXiv **v7, 2022-08-25**: https://arxiv.org/html/2010.09686v7. Best locators: **section 4**, capital-process construction and admissible predictable bets; section 2 for test-supermartingale/CS definitions. Journal DOI: https://doi.org/10.1093/jrsssb/qkad009; publisher online date **2023-02-16**, print/issue date **2024-02-08**. The bounded-support and predictable-bet conditions are substantive assumptions, not consequences of clipping.
- **S3 — Wang and Ramdas, _False discovery rate control with e-values_.** Verified arXiv **v5, 2021-12-15**: https://arxiv.org/html/2009.02824v5. Best locators: **section 5, Theorem 2**, and **section 5.1** on self-consistent/post-selection procedures. DOI: https://doi.org/10.1111/rssb.12489; online **2022-01-11**, print/issue **2022-07-01**. Relevant for what arbitrary-dependence FDR control means—and why it is not a probability of any future harmful incumbent.

### LP economics and reference/settlement mechanics

- **S4 — Milionis, Moallemi, Roughgarden, and Zhang, _Automated Market Making and Loss-Versus-Rebalancing_.** Latest inspected arXiv **v6, filed 2026-08-20**, with manuscript header **“Current version: May 3, 2026”**: https://arxiv.org/html/2208.06046v6. Best locators: **section 3.1** for frictionless-model assumptions, **section 4** for market-risk/residual decomposition, and **section 7.1, equation (24)** for measured hedged P&L. The authors explicitly leave practical hedge frictions and implementation costs to practitioners. This supports the measurement distinction, not the claim that Canary holders receive an actual hedge.
- **S5 — Chainlink official Data Feeds overview.** Pinned source: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/overview.mdx. Best locator: **lines 150–172**, especially **162–172**. Repository snapshot commit `805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9`, dated **2026-11-18T17:11:49Z**, verified at https://api.github.com/repos/smartcontractkit/documentation/commits/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9. Strongest primary source for heartbeat versus arrival, timestamp checks, cross-network/wrapped-asset differences, and composite error.
- **S6 — Uniswap v4-core official source.** Pinned `Pool.sol`: https://raw.githubusercontent.com/Uniswap/v4-core/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol, **lines 206–236**. Pinned `PoolManager.sol`: https://raw.githubusercontent.com/Uniswap/v4-core/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/PoolManager.sol, **104–114, 145–183, 291–296**. Repository snapshot commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6`, dated **2026-10-23T16:23:26Z**, verified at https://api.github.com/repos/Uniswap/v4-core/commits/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6. Direct evidence for current-price removal inventory and settlement conditions, not proof of a particular vault's complete exit path.
- **S7 — Chainlink official Data Feeds API reference.** Same **2026-11-18** repository snapshot: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/api-reference.mdx. Best locators: **44–53** for decimals; **89–111** for `latestRoundData`, timestamps, and deprecated `answeredInRound`.
- **S8 — Chainlink official feed selection and L2 sequencing guidance.** Same **2026-11-18** repository snapshot. Selection: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/selecting-data-feeds.mdx, best locators **11, 227–241, 251–271, 314–320**. Sequencer: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/l2-sequencer-feeds.mdx, **10–23, 167–175**. Source-backed reasons to keep wrapper/basis, data availability, and L2 recovery assumptions explicit.

### Ongoing-risk design analogy and live configuration metadata

- **S9 — Morpho, _Roles & Capabilities_.** Undated documentation, accessed **2026-11-19**: https://docs.morpho.org/curate/concepts/roles/. Best locators: **Morpho Vaults V2 Curator, Allocator, Sentinel**. Separates risk parameters from execution; cap increases are timelocked and decreases can be immediate. An analogy for persistent constraints, not a Canary integration or performance/safety proof.
- **S10 — Morpho, _(De)List Markets (in MorphoMarketV1AdapterV2)_.** Undated documentation, accessed **2026-11-19**: https://docs.morpho.org/curate/tutorials-v2/market-listing/. Best locators: **Cap hierarchy**, **Listing / Method 2** relative-cap caveat, and **Delisting / verify remaining exposure**. Explicitly says allocation-time relative caps can later be exceeded and zero caps do not withdraw existing assets.
- **S11 — Public mainnet reference-data directory used by Chainlink's feed listings.** Mutable JSON, no publication date; fetched **2026-11-19**: https://reference-data-directory.vercel.app/feeds-mainnet.json. Exact records are identified in section 6.2 by name/path/proxy, with `threshold` and `heartbeat` fields. Source for configuration metadata only; no onchain round-age or SLA conclusion.

**Best reading order:** S1 for the actual statistical claim; sections 3–4 of this note for the independent counterexamples/accounting; S4 for hedged-versus-raw economics; S5/S8 for oracle assumptions; S6 for what an in-kind removal actually returns; S9/S10 for persistent cap design and its limits.

[S1]: https://arxiv.org/html/2210.01948v2
[S2]: https://arxiv.org/html/2010.09686v7
[S3]: https://arxiv.org/html/2009.02824v5
[S4]: https://arxiv.org/html/2208.06046v6
[S5]: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/overview.mdx
[S6]: https://raw.githubusercontent.com/Uniswap/v4-core/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol
[S7]: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/api-reference.mdx
[S8]: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/selecting-data-feeds.mdx
[S9]: https://docs.morpho.org/curate/concepts/roles/
[S10]: https://docs.morpho.org/curate/tutorials-v2/market-listing/
[S11]: https://reference-data-directory.vercel.app/feeds-mainnet.json
