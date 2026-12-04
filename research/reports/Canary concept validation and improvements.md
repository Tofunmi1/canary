# Canary concept validation and improvements

**As of 2026-11-19 · Decision support for the project founder/builder**

**Canary has strong, direct UHI11 fit and a coherent discovery/accountability proposition, but depositor economic value remains unestablished.** Bounded live trials, comparative records, and earned authority match the guides. Reported hedged performance persists in some configurations, yet active families often underperform for unhedged liquidity providers (LPs), and replays omit Canary's full benchmark rule. The combination is plausibly distinctive, not globally first: its components have precedents. Continue concept validation, resolving mandate, benchmarks, fees, trial financing, capacity, and post-promotion limits before substantial implementation. Theme fit and statistical qualification do not establish willingness to pay. ([Theme guide, §§05/07/11][theme]; [Round 3:185–203][round2]; [prior-art research:36–78][prior-note])

**Scope and evidence standard.** This report combines four new research notes, LMS guides, proposals, and targeted methodology inspection. Existing “locked,” “decided,” “verified,” and “proven” labels are neither fresh instructions nor independent validation. Researchers' primary-source findings are distinguished from reported simulations, deductions, and open questions. **No full replay was independently rerun or production security audit performed.** The assessment concerns concept coherence, not code readiness, test counts, or deployment progress.

## 1. Canary follows the theme most closely when it connects earned authority to depositor accountability

The theme is “Make Uniswap the home of curated liquidity”: package expertise, automate management, and make it accountable. Canary directly addresses manager records and curator economics, partially addresses wrapper trust and rebalance costs, and does not prove re-centering improves returns or eliminate all trust/MEV. It need not implement all sixteen illustrations: these are **“Official Prompt Examples,” not a checklist**. ([Theme guide, §02:15–28; §03:34–42][theme])

| Best-fitting guide direction | Why Canary fits | Boundary that the pitch should preserve |
|---|---|---|
| **04.04 performance-gated capacity; 04.01 high-water-mark fees** | Small trials earn permission to manage more capital; compensation is intended to depend on comparative performance. These are the clearest fit. | Performance-gated capacity is already a guide example, not Canary's invention. The guide's fee example uses peak share price; a passive-relative hurdle is Canary's additional choice. (§07:120–135) |
| **02.03 multi-manager allocator; 02.04 exit-protected following** | Concurrent strategy sleeves can receive different allowances, while depositors can leave without manager cooperation. | An allowance is not an executed capital transfer. In-kind exit does not guarantee preserved dollar value. (§05:82–89) |
| **Signed intents, bounded permissions, track records, succession** | Authorized actions, enforced bounds, comparable receipts, and notice-based manager changes match the white-space objectives. | Permissionless execution is not keeper-free liveness; receipts are not automatically a complete reputation standard; manager succession is not hook replacement. (§09:170–185) |
| **03 auto-rebalancing; 04.02 shadow evaluation** | Strategies supply off-chain decisions for hook execution; passive controls support comparison. | Canary is an accountability layer, not necessarily an autonomous oracle-triggered rebalancer. A candidate funded with real capital is probation, not the example's zero-capital shadow strategy. (§06:94–112; §07:124–127) |

Table locators refer to the [theme guide][theme]. The story is **bounded automation → observable outcomes → earned authority/pay → informed succession and independent exit**. Do not reuse the older coverage tally: it incorrectly omits signed intents. ([coverage:19–43][coverage]; [proposal:17–24][idea])

The rubric weights Original Idea **30%**, Unique Execution **25%**, Impact **20%**, Functionality **15%**, and Presentation **10%**—not an invented judge score. Submission separately requires a valid v4 hook/direct interface, newly written workable/original-or-credited code, public/pre-cleared repository, explainer, partner disclosure, compliance with returning-team restrictions, and tests **or** a functioning frontend. Neither frontend nor testnet deployment is individually mandatory. “No partner integrations” is permitted; only built integrations count. The explainer is ≤5 minutes, without AI voices. These are eventual submission rules, not today's concept verdict. ([Guidelines, §05:65–85; §06:93–107; §08:137–141][guidelines])

### One pooled mandate emerges, but several economic policies remain contradictory

The coherent reconstruction is **one declared mandate per pool/deployment**: pooled depositor claims, a configured/passive incumbent, and small funded trials. Curators sign bounded actions; hook-controlled custody/enforcement executes and records them. Scores update dimensionless betting wealth and allowances, subject to stress caps and promotion gates. Depositors own the pooled mandate, not necessarily a manager-specific sleeve. ([learning:13–35][learning]; [CanaryHook.sol:235–261,335–417][hook])

Notice permits **exit before manager succession**, not a separate right to stay on v1; that requires separate claims/capital and transition rules. Promotion changes authority, not inventory: subsequent funding/repositioning has costs. Manager replacement differs from hook replacement: the hook address is part of pool identity. A new hook generally requires new-pool liquidity migration; same-address proxy upgrades introduce a separately disclosed trust model. ([CanaryHook.sol:364–375][hook]; [pool identity][poolkey]; [hooks documentation][hooks-doc])

| Unresolved issue | What the documents conflict about | Necessary concept repair |
|---|---|---|
| Capacity rule | The updated proposal adopts betting wealth, but its body still describes additive-increase/multiplicative-decrease. Older proofs use clipped scores. | Publish one current rule and its actual assumptions. Do not combine different rules' proofs. ([proposal:3,20,33][idea]; [maths:3–16][maths]) |
| Observation clock | Daily endpoints were called correct; later research uses feed-round checkpoints, then paid delayed `poke()` execution. | Freeze measurement intervals, permitted delay, missed-data treatment, and payer. ([proposal:80][idea]; [Round 2:80–94][round2]) |
| Benchmark and pay | The proposal says relative net asset value (NAV) high-water mark; the source accumulates scored-dollar excess. A “plain” variant still uses hedged wealth/fees plus a raw promotion filter. | Align authority, compensation, and displayed outcomes with the declared investor mandate. ([proposal:22,35][idea]; [CanaryHook.sol:343–356][hook]) |
| Static strategies | The baseline note excludes unchanged static ranges from paid skill; Round 3 suggests static-range promotion. | Choose configuration value or dynamic skill as the compensated service. The identical-own-twin rule cannot do both unchanged. ([novelty:89–95][novelty]; [Round 3:196–199][round2]) |
| Protection after promotion | Candidate caps are explicit; the eventual incumbent holds the main exposure without that same cap. | Retain a mandate-level risk envelope after succession. ([Round 3:201–203][round2]) |

**Preserve all-pool scope.** Compatibility, evidence adequacy, funded discovery, and launch priority are separate. Thin pools may remain supported with insufficient-evidence status or sponsor-funded measurement. Admission restrictions require an explicit decision—not a WBTC-only reversal. Compatibility does not mean retrofitting arbitrary existing pools or uniform oracle/reward semantics. The proposed ~100-swaps/day or $1,000/day screen separates one dataset outlier; it is no universal adequacy/break-even law. Late Round 3 supersedes earlier ETH/WBTC and ETH/DAI “no winners” labels. ([scope:278–287][replay]; [Round 3:181–183,205–216][round2])

## 2. The economic test is net investor value, not a favorable hedged leaderboard

### A useful skill diagnostic is not a delivered hedge

An unhedged LP owns token exposure and market-making cash flows. The loss-versus-rebalancing (LVR) paper decomposes profit into market-exposure profit plus fees minus LVR, under its model. Removing exposure aids attribution, not the customer's wallet. The paper explicitly rejects the inference that every investor should delta-hedge and discusses trading/financing frictions. Same-pool strategies can have different inventory paths; their exposure need not cancel. ([LVR, Theorem 1/Eq.13; §5.2; §§7.4–7.5][lvr])

The replay algebraically removes marked exposure without funded hedge positions, collateral, fills, or financing. Included LP costs cover conversion fees/spread, unfavorable pool/reference basis, and gas; executed hedge costs/liabilities are absent. Call it **synthetically delta-adjusted LP performance, net of included LP costs**, not hedge-inclusive depositor return. Its whole-hour reference-basis adjustment also needs a causally available replacement. ([judge.py:18–23,53–58,114–119,216–221][judge]; [economic research:75–99][econ-note])

An actual hedge must specify exposure. Hedging **the difference from passive** preserves passive exposure and may require longs or shorts. Hedging all candidate exposure targets neutrality and needs an equally funded passive-plus-hedge control. Include margin, cash, fills, signed funding/borrow costs, basis, liquidation, and closeout in investor NAV. Funding may earn or cost money. The proposed spot-inventory matching alone does not establish either hedge; token-relative delta adjustment is not necessarily dollar neutrality. ([Derive perpetuals][perpetuals]; [products][products]; [Round 3:194–198][round2])

### The strongest reported results narrow the claim rather than validate the vault

The following are **repository-reported simulations, not independently reproduced outcomes**.

| Reported finding | What it supports—and does not |
|---|---|
| **45 of 58** prior hedged winners win in the next observed window; median next-window hedged excess **+4.2% APR**. | Promising configuration-transfer evidence under the synthetic full-range comparison, not the complete Canary rule or executable investor return. |
| Next-window raw excess medians: re-centering **−10.4% APR**, range-order **−12.9%**, trend **−16.2%**, volatility-scaled **−42.5%**. | A serious mismatch with ordinary LP outperformance. These are excess statistics: negative excess need not mean negative absolute return. |
| A prior-window raw filter still leaves a next-window median of **−6.5% APR** in the stated subset. | The raw gate does not resolve the mandate problem. |
| Pipeline: **10 promotions among 260 candidates**, nine retrospectively labeled hedged winners, median day **160**. | A score/promotion operating point, not a net-vault outcome; the report itself rejects annualizing its final 5–30 days as useful evidence. |

Source: [Round 3:185–194][round2]. “Winner” means positive full-range-relative synthetic APR and ordinary daily `t ≥ 2`, without autocorrelation correction. Persistence transfers configurations between summaries, not continuous inventory, hedge balances, fees, or high-water marks. The date table leaves an April 26–May 20 gap despite “contiguous” wording. Explored regimes are not pristine holdouts. ([Round 2:9–17][round2]; [judge.py:451–469][judge]; [persist.py:5–20][persist])

**Most importantly, the replay does not test the advertised full rule.** Canary proposes

```text
x_t = h_candidate,t − max(h_incumbent,t, h_full-range,t, h_frozen-own-range,t).
```

Here `h` is a comparable delta-adjusted epoch return. The own control must freeze the entry portfolio, including multiple positions—not reset after losses or each rebalance. The judge subtracts full-range only; pipeline/persistence consume its summaries. Static candidates do not supply each candidate's frozen own-range control, even with a full-range incumbent. The pipeline uses uncapped wealth and lacks a portfolio allocation/fee/notice/succession ledger. Its whole-window “true winner” label includes information unavailable at promotion. **Winner and promotion counts are not end-to-end validation.** ([proposal:19][idea]; [judge.py:351–381][judge]; [pipeline.py:13–32][pipeline]; [economic research:110–116][econ-note])

### Choose a feasible mandate benchmark, then distinguish configuration from dynamic skill

Full-range tests a broad LP alternative, not every customer's sensible passive choice—especially for stable pairs. Frozen-entry controls test subsequent actions; incumbent controls test replacement versus retention. An epoch-wise maximum selects each period's best comparator after the fact: a conservative **skill hurdle**, not necessarily an investable customer alternative. ([economic research:103–144][econ-note])

For an unchanged candidate and identical own-range twin—matching entry capital, inventory, fees, compounding, and flows—returns equal before manager costs. Therefore `h_static − max(h_incumbent, h_full, h_own) ≤ 0`. Static selection may benefit investors; this rule intentionally removes its credit. “Static” strategies with active stops/reopening are outside that identity. Compensate configuration expertise through an explicitly different lane, not a silently weakened dynamic-skill claim. ([economic research:118–144][econ-note]; [judge.py:107,124–154][judge])

| Design alternative | Benefit | Explicit tradeoff |
|---|---|---|
| **A. Strict dynamic-skill tournament** | Preserve the full-max delta-adjusted test; keep static ranges in a separate configuration lane. Require economic/risk eligibility before customer capital or pay. | Closest to the original attribution claim, but current results do not validate it; it can honestly find no qualifying manager. Synthetic skill is not itself payable investor surplus. |
| **B. Mandate-aligned ordinary-LP allocator — recommended default** | Use a prospectively declared, risk-appropriate passive portfolio; judge delivered **net raw** outcomes for authority/replacement and compensation. Keep full-max/hedged scores as diagnostics. | Aligns pay with assets investors actually hold, but raw comparisons are noisier and include exposure/allocation choices. Constrain and disclose risk; call success mandate outperformance, not pure direction-free alpha. |
| **C. Actually hedged professional mandate** | Put LP, executed hedge, cash, and collateral in one NAV, compared with the same capital/exposure target in passive plus hedge. | Can monetize the residual if costs permit, but adds financing, venue, basis, margin, and exit risks. Demand and net economics remain unestablished. |

These are recommendations, not accepted decisions. **B is the restrained default**, not a prediction of active success. Budget discovery and separate configuration pay from own-twin skill fees. Choose A if strict attribution is essential; investigate C if hedge-capable buyers appear. A changed primary score needs newly justified statistical claims, not the old proof. ([economic research:334–353][econ-note])

### Exact fee arithmetic is narrower than an economically exact passive alternative

Uniswap fees equal existing liquidity times inside-fee-growth change divided by Q128, with protocol rounding/wraparound. Reconstructed state supports **exact conditional accounting on the observed path**. Valid tick history remains necessary; dust probes cannot recover missing history or establish funded capital. Match finite ticks, asset mix, idle fees, collection/compounding, and costs to the benchmark. ([Position][position]; [StateLibrary][state]; [economic research:146–164][econ-note])

The replay includes dilution, `L_candidate/(L_historical + L_candidate)`, but retains historical prices/swaps and simulates candidates separately. It does not resolve simultaneous competition or endogenous liquidity/price paths. Small-sleeve performance is no incumbent-scale assets-under-management (AUM) capacity curve. Nor is external historical revenue guaranteed to a new Canary-keyed pool: hooks are fixed at creation and do not guarantee frontend routing. ([judge.py:190–205,339–342][judge]; [FLAIR, §2.3][flair]; [hooks documentation][hooks-doc])

Exact fee growth is not proof of outside value: core warns donations can inflate it. Exclude capital transfers/gifts from trading gain, distinguish curator/affiliate subsidies from external revenue, and evaluate the affiliated balance sheet and future promotion payoff—not only the trial's receipts. ([StateLibrary:147–155][state]; [economic research:172–174][econ-note])

### Compensation and discovery must reconcile at the depositor portfolio level

Ordinary-mandate incentive fees should use **net, flow-adjusted depositor outperformance with a high-water mark (HWM)** and continuous passive index. Translate relative NAV into an asset-valued fee base; minted fee shares dilute holders. Settle before flows, apply cohort/equalization rules, mirror benchmark flows, and preserve loss/HWM history through allocation, succession, and restarts. Added sleeve capital is not alpha. ([economic research:178–240][econ-note]; [Derive fees][derive-fees])

Winning-sleeve fees can coexist with **whole-vault** underperformance. Cap total payouts by aggregate net relative-HWM surplus, including common costs and failed trials; sleeve contributions divide, not enlarge, that budget. Relative-only fees can pay for losing less while both portfolios fall. An additional absolute-recovery hurdle would withhold pay for defensive relative value during drawdowns. Crystallized fees remain option-like unless vesting/refunds are specified. ([economic research:219–258][econ-note])

Fund principal, a separate curator bond, operations, checkpoint tips, and any hedge margin. Trials gather evidence, not a default salary. Illustrative 0.4% allocation × ~4% eligible annual residual gives **0.016% of pool NAV/year before curator fees**. If payable, a hypothetical 20% take is ~$32/year per $1 million NAV before expenses—not a measured quote. Months of trial need accepted terms and credible future AUM. ([proposal:70][idea]; [Round 3:203][round2])

“Self-financing checkpoints” remains a hypothesis. Reported ~$6/checkpoint and 2–4% fee spending use specific gas/ETH-price assumptions, not all-in costs. Pool fees need not be collectible vault revenue; timeouts may need cash despite insufficient accrual. Paid `poke()` moves work off swaps, not out of investor economics. Prefer curator/sponsor-funded trials or an opt-in discovery reserve with aggregate recurring-spend/loss budgets. Historical fees and imagined promotion income are **not validated willingness to pay**. ([Round 2:59–94][round2]; [economic research:260–304][econ-note])

## 3. Statistical evidence can justify controlled exposure, not certify safety or fair exits

### The probability bound requires a conditional null and admissible factors

For one candidate/test, evidence wealth `W` starts at one and multiplies `max(0,1+kappa*x_t)`, subject to a fixed upper cap. It is not token wealth. Here `x_t` is a decimal epoch score, `b>0` its configured scale, `lambda>0` betting aggressiveness, and `M>1` the crossing threshold. An anytime bound requires **nonpositive conditional expected score at every epoch/history**, not merely negative historical average or “unskilled” status. Scores must be adapted/integrable and finite nonnegative bets selected before each score. The original linear factor must already be nonnegative almost surely:

```text
kappa = lambda / b
E[x_t | information before epoch t] <= 0
1 + kappa*x_t >= 0, equivalently x_t >= -1/kappa = -b/lambda.
```

Unit-started wealth with a fixed upper cap is then a nonnegative test supermartingale: `P_null(ever reaching M) ≤ 1/M`. Independence/normality are unnecessary **under these conditional assumptions**. For `0 < lambda ≤ 1`, `x ≥ −b` is sufficient but stronger than necessary; only `lambda = 1` makes `b` the killing boundary. Stops do not prove support: jumps, delayed inclusion, benchmark returns, and errors affect the whole score interval. The reported 0.5% stop has median worst epoch −0.67%. ([SAVI, §§2.2–2.5][savi]; [betting, §4][betting-paper]; [Round 2:140–153][round2]; [guarantee research:84–143][risk-note])

An **upper cap** cannot increase evidence wealth. Clipping downside scores or flooring negative factors truncates rare losses and can subsidize wealth under the original-score null. A researcher-derived i.i.d. counterexample uses `kappa=200`: +0.05% with probability 0.999, −49.95% with probability 0.001. Mean score is zero, but floored factors are 1.1 and zero. After 32 uninterrupted gains wealth crosses `M=20`, with probability **~97%**, not 5%. This is a deduction, not a market-tail estimate. “1/M plus gap probability” also fails and was withdrawn. ([guarantee research:145–218][risk-note]; [replay:103][replay])

Without support, justify conditional control of the **whole factor**, normalize tails validly, or withdraw the guarantee. A finite-horizon allowance needs future conditional-tail bounds, not mean-removed bootstrap averages. Reported 0.89% crossing versus nominal 2% is selected-model calibration, not live safety. Across `K` null attempts the union bound is `min(1,K/M)`: prebudget candidates, pools, searches, restarts, affiliates, and versions. Seven qualifying epochs may restrict crossing, not produce `(1/M)^7`. ([Round 3:182–183][round2]; [guarantee research:190–240][risk-note]; [SAVI, §6.4][savi])

### The scored-loss floor does not survive arbitrary allocation changes

Under **fixed reference notional**, constant `kappa`, and exact actual exposure `q_t=w0 W_(t-1)` (seed fraction `w0`), additive scored P&L has floor `−w0/kappa` without negative-factor overshoot; upper-cap surplus cannot worsen it. Overshoot needs tail correction. This bounds scored relative loss, not absolute NAV. Fees, variable NAV, flows, resets, and other allocations need new accounting. The old logarithmic luck-fee bound requires its capped/coupled fee base; capped wealth alone does not cap continuing gains or arbitrary HWM payouts. ([maths:9–16][maths]; [proofs:10–18,25–29][proofs]; [guarantee research:273–407][risk-note])

**Smaller stress-capped allocations need not preserve that floor.** A two-epoch deduction uses `w0=1%`, `kappa=200`, scores +0.5% then −0.5%, wealth `1 → 2 → 0`. Invest 0.1% then 2%: both fit `w0 W`, but cumulative scored loss is **−0.95 basis points**, below the original **−0.50 bp** floor. Evidence credited a barely captured gain before capital bore the loss. This refutes a proof extension, not an alleged exploit. Separate evidence/capital/spend ledgers or prove a new coupled rule. ([guarantee research:302–333][risk-note])

Physical sleeve bounds need isolated unleveraged assets without spillover liabilities; retries, other sleeves, and incumbents also consume capital. Hedged stress differs from raw stress: an ideal full-range 20% price fall loses ~10.6% raw but ~0.56% delta-adjusted. A stress scenario is not an almost-sure maximum. Separate confidence `M` from AUM caps: at a 1% seed, raising `M` from 20 to 50 raises nominal uncapped capacity from 20% to 50%, not just confidence. ([guarantee research:335–387][risk-note])

### Promotion must retain limits because evidence cannot certify future honesty

Honest and sleeping-malicious managers can behave identically before promotion; genuine historical edge makes the no-edge null inapplicable. Retain incumbent dollar/percentage, inventory/action, joint raw-loss, growth, and reduce-only emergency limits. Aggregate correlated candidates, idle assets, and hedge/collateral liabilities. Notice/exit protects consent, not remaining or delayed holders. Allocation-time caps can drift with prices/NAV; reduced allowances do not remove positions. ([guarantee research:242–256,409–461][risk-note]; [Morpho caps][morpho-caps])

Bonds provide **specified collateral coverage**, not universal insurance. Define covered liability, current-AUM exposure, liquid haircutted collateral, claim horizon, competing claims, depletion, and depositor restitution. Treasury slashing is not reimbursement. Fixed bonds may become inadequate after deposits/promotion; paid fees are not automatically clawed back. Market losses, malicious leakage, and benchmark shortfalls require different terms. ([guarantee research:463–478][risk-note])

### References price assets imperfectly; in-kind exit returns actual inventory

Feeds are references, not “true price.” Chainlink rounds follow deviation/heartbeat triggers, not streaming; networks can delay arrival. Check timestamps, quality, and asset identity. ETH/USD plus stablecoin=1 misses depegs; BTC/USD misses wrapper distress. Composed prices need both legs, asynchronous handling, and separate feed/token decimals. Directory metadata guarantees neither availability nor error bounds. Two disagreeing sources detect trouble; they are not an honest two-of-three median. ([overview:150–172][chainlink-overview]; [selection:251–271][chainlink-selection]; [directory][feeds]; [guarantee research:480–565][risk-note])

Distinguish **actual inventory marked at reference R** from **hypothetical inventory after restoring pool price to R**; Canary describes the latter. With liquidity one, square-root bounds `[0.8,1.25]`, reference one, and pool price 0.64, virtual holdings are 0.20/0.20 versus removable principal 0.45/0. The virtual mark is lower in this fixed-principal model at an accurate reference. That proves neither fair issuance, realized proceeds, nor a before/after loss bound between two lower marks. Include idle tokens, fees, claims, and liabilities. ([CanaryMath.sol:19–36][canary-math]; [guarantee research:567–621][risk-note]; [removal accounting][pool])

Oracle-independent exit divides **recoverable tokens** without forced swaps, still depending on chain/hook/settlement availability, claims accounting, transaction capacity, and transferable tokens. Depreciated/depegged baskets and earlier unfair oracle-priced issuance/fees remain possible. Bad-data modes should halt new evidence, disputed fees, and risk increases while preserving reference-independent withdrawal where feasible. Define non-cherry-picked catch-up. Five-minute poke targets and six-hour backstops are not unconditional deadlines. ([guarantee research:552–565,623–642][risk-note]; [PoolManager][manager])

## 4. Prior art validates the components, while the controlled live experiment remains a plausible distinction

| Established feature | Verified precedent in the reviewed material | Plausible Canary differentiator |
|---|---|---|
| Performance-driven promotion | Pinned **AgentFloat FloatVault** compares owner/promoter-posted scores and consecutive wins, with override routes. Real deposits fund its active strategy; promotion attempts wholesale internal transfer. | Contract-computed, time-aligned evidence from concurrently funded LP trials and precommitted controls—not promotion alone. ([FloatVault:69–88,157–218][floatvault]) |
| Graded allocation and contract valuation | **Yearn** has authorized target/max debt allocation and on-chain strategy report valuation; **Morpho V2** has absolute/relative risk caps, adapter valuation, and fee accounting. | Evidence provenance and the rule connecting paired experimental outcomes to allowances. “Other vaults do not compute P&L on-chain” is false. ([Yearn allocator][yearn-allocator]; [Yearn vault][yearn-vault]; [Morpho source][morpho]) |
| Bounded management and batch checks | **Arrakis** documents oracle-valued rebalance checks; **Aera** verifies guardian operations with pre/post hooks and permission constraints. | Linking those constraints to sleeve experiments and retaining them through succession. ([Arrakis oracles][arrakis-oracles]; [Aera:126–150][aera]) |
| Benchmark-relative HWM fees | **Derive** documents benchmark-denominated HWM and dilutive settlement. **Smilee** distinguishes LP-relative APY from total performance; its inspected fee page says Earn LPs pay no fee. | LP-specific controls and investor-consistent accounting. Smilee does not substantiate the older curator-fee attribution. ([Derive fees][derive-fees]; [Smilee payoff][smilee-payoff]; [Smilee fees][smilee-fees]) |
| Independent proportional exits and authority handoff | **Charm's reviewed v3 vault** returns both tokens pro-rata and can change strategy authority; **Morpho V2** documents adapter-dependent in-kind/forced deallocation. | Native exit inside the same bounded LP accounting domain, not unique exit rights or costless hook migration. ([Charm:213–246,558–565][charm]; [Morpho README:57–69][morpho-readme]) |
| Dynamic LP fee policy | **Uniswap's VolatilePairHook** already has directional/displacement fee controls; official docs cover broader dynamic-fee designs. | An oracle-deviation policy variant, not standalone firstness or proven manager alpha. ([Volatile fee calculation][volatile]; [dynamic-fee documentation][dynamic-doc]) |

AgentFloat deployment is **self-reported and inconsistent**: mainnet claims coexist with unfinished/not-deployed settlement; no explorer bytecode or audit was verified. Its source remains prior art. Arrakis/Derive docs establish documented mechanisms, not verified deployment behavior. This bounded review and the LMS directory search cannot establish global firstness. ([README][float-readme]; [prior-art research:20–78][prior-note])

**Salt separates identity, not financial isolation**. Owner/range/salt keys do not segregate shared token balances or liabilities. Sleeves need inventory, fee/cost attribution, flows, claims, permissions, and risk ownership. Settled PoolManager actions can still lose value; hook-initiated paths cannot rely on skipped self-callbacks. These are conceptual boundaries, not alleged Canary bugs. ([PoolManager:104–113,159–183][manager]; [StateLibrary:230–241][state]; [prior-art research:88–140][prior-note])

An active-liquidity-manager (ALM) integration should be **load-bearing**: actual signed strategies, capital/distribution, or essential custody/valuation—not a copied algorithm/logo. Native intents are clearest. Arrakis private NFT/vault sleeves could support graded capital, contrary to older claims, but require verified source/ABI, authorization, compatibility, fees, upgrades, and exits. Generic-hook module documentation does not prove Canary LP-admission compatibility. Aera requires protocol whitelist acceptance and vault authorization; absence of an EOA restriction is not permissionlessness. These are optional routes, not partnerships. ([Arrakis ownership][arrakis-private]; [v4 module][arrakis-module]; [Aera:523–534][aera]; [Guidelines:§08:137][guidelines])

Dynamic fees are a **separate pool-pricing decision**. Fixed-path surcharge/shadow calculations miss rerouted, resized, absent swaps and future inventory. Losing adverse flow alone need not harm LPs, but endogenous price correction, routing, competition, retail execution, and gas preclude “fully bounded downside.” A fee cap bounds charges, not yield loss. Make the policy quoteable and test prospective net LP wealth. Passive twins also benefit; active alpha is not rescued. Dynamic capability is chosen at pool creation. ([Round 2:124–136][round2]; [fee design:47–63][fee-policy]; [economic research:322–332,406–408][econ-note]; [fee capability][dynamic-doc])

## 5. Continue with a narrower promise and evidence gates, not a larger feature stack

### Recommended concept wording

> **Canary is a Uniswap v4 curated-liquidity accountability mechanism. Depositors choose a declared mandate/discovery budget. Strategy versions undergo bounded funded trials against precommitted controls; earned authority remains subject to capital/risk limits. Ordinary-LP compensation depends on net, flow-adjusted outperformance of the disclosed passive alternative; hedged scores are diagnostics. Succession follows notice and bounded transition. Holders can request actual pro-rata assets without curator cooperation or oracle-priced forced conversion. Broad pool compatibility is separate from evidence, funding, and feed adequacy.**

This proposed revision is not an accepted decision. It drops unearned alpha, internal-hedge, unconditional-insurance, and keeper-free promises.

| Priority/rank | Improvement before substantial implementation | Decision or evidence it should produce |
|---|---|---|
| **P0–1** | Choose investor exposure/reporting currency (numeraire), passive baseline, static-configuration lane, authority score, and HWM/portfolio fee policy. | One intelligible ordinary-LP offer—or an explicitly different A/C mandate. Resolve raw-versus-hedged and static-promotion contradictions first. |
| **P0–2** | Separate evidence wealth from deployable AUM and actual discovery spending; retain incumbent risk limits. | Per-sleeve and aggregate dollar/NAV, recurring-burn, stress, growth, and retry budgets. Withdraw any loss-floor claim not valid for actual allocations. |
| **P0–3** | Write the trial's financial contract and observation service. | Identify principal, bond, operating/gas reserves, timeouts, compensation, accepted trial duration, and contingent post-trial AUM. No hidden passive-depositor subsidy. |
| **P0–4** | Freeze score/clock/reference/exit semantics and statistical scope. | Exact rule, full controls, valid support/factor claim or honest limitation, experiment-family error budget, and actual-versus-virtual asset ledger. |
| **P1–1** | Obtain buyer, curator, and deployer commitments—not merely positive reactions. | Quoted costs and a funded mandate with accepted no-winner and succession terms. |
| **P1–2** | Run the exact-policy held-out net-vault and capacity experiments below. | Delivered portfolio value including losers, all costs, realistic AUM, and meaningful post-promotion history. |
| **P1–3** | Challenge provenance, valuation, isolation, liveness, and continuing-risk assumptions at concept level. | Reconciled accounting and narrowed claims under adverse states, not a substitute production audit. |
| **Later** | Add one genuine integration, separately evaluate dynamic fees, and seek external interface adoption if buyers need them. | An essential verified route or demonstrated pricing benefit—not a sponsor-name shortcut, “standard” without adopters, or another unvalidated product. |

### Concrete experiments must test the promised rule and customer journey

**Demand experiment.** Ask LPs about actual delegation, exposure, fees, exits, and payment versus passive; show a hedged-win/raw-loss example. Obtain hedgers' instrument/financing/collateral costs and curators' trial-duration/bond tolerance, operating quotes, benchmarks, and minimum future AUM. Ask deployers to identify bootstrap capital, swaps, and checkpoint/discovery sponsors. Seek funded offers and willing operators, not enthusiasm. Separately test payment for **reliable rejection/protection without any promotion**, not just higher returns. ([product research:284–308][theme-note])

**Holdout/net-vault experiment.** Precommit versions, benchmarks, adaptation, costs, exclusions, retry/error budgets, and policy before untouched chronological/prospective evaluation. Include losers, no-winner pools, multiple regimes, and continuous inventory/HWM state. A required arm uses the **exact proposed full rule**, `h_candidate − max(h_incumbent, h_full-range, h_frozen-own-entry-portfolio)`, declared capped/floored wealth, actual stress-capped allocations, raw gate, promotion/notice, and portfolio fees. If B is accepted, evaluate it as primary and label full-max separately; B's success would not validate A. ([economic research:355–404][econ-note])

Compare equal external capital/flows across passive without Canary overhead, Canary baseline without challengers, and the allocator. Reconcile onboarding/conversion/mint/burn, fees/idle inventory/compounding, checkpoints/overhead, failures, allocations, compensation dilution, succession, and exits. C must include hedge fills/funding, cash/margin, failed execution, and closeout. Report compounded flow-unitized net relative NAV and terminal wealth, not summed excess APR; separate subsidies/refunds. Observe meaningful discovery **and post-promotion** history, not an annualized final week. Test 1×/5×/20× trial capital through intended incumbent AUM with fee competition, realistic execution, and new-pool flow assumptions. ([economic research:366–404][econ-note])

**Mechanism/assumption experiments.** Reconcile both counterexamples; evaluate correlated retries and a winning sleeper that changes behavior after promotion. Jointly stress incumbents/candidates, absent/delayed checkpoints, stale/asynchronous feeds, depegs/wrappers, pool/reference divergence, depleted/diluted bonds, and uncooperative-curator exits. Require third-party reconstruction of scores/allowances from positions, flows, costs, references, and receipts—not privileged score uploads. Retain disputed/excluded states as adverse scenarios; deleting artifacts does not prove tail absence. These are future experiments, not performed here. ([guarantee research:666–694][risk-note]; [prior-art research:228–238][prior-note])

| Evidence gate | Continue | Revise, stop, or declare inconclusive |
|---|---|---|
| **Paying problem and supply** | A capital provider accepts the mandate/budget and a real curator accepts financially specific terms; a deployer can fund liveness/bootstrap. | Retarget if only hedge-capable professionals value it. Park commercial expansion if nobody funds discovery or credible future AUM. |
| **Delivered economics** | Proposed gate: positive aggregate net surplus over **both** passive and no-challenger controls, with a predeclared dependence/multiplicity-adjusted confidence analysis supporting it. | Negative or economically negligible net benefit rejects the active-return claim. Insufficient precision is inconclusive, not proof of success or impossibility. |
| **Scale and robustness** | Positive marginal benefit at authorized AUM, accepted risk/spend constraints after promotion, and resilience to predeclared adverse cost/basis scenarios. | Cap economic capacity or revise the mandate when small-sleeve edge disappears. Do not extrapolate its APR. |
| **Exact skill and guarantees** | The full-max arm supports the strict claim if retained; any anytime/error or loss bound applies to the exact score, factors, allocation, and attempt family. | Full-twin success alone fails this gate. Remove unsupported guarantees rather than citing bootstrap rates as proof. |
| **Discovery without alpha** | A buyer explicitly values auditable manager selection, consent, and rejection enough to cover its costs. | If active net value and paid discovery demand both fail, stop/park the allocator thesis. Dynamic fees do not validate it by substitution. |

### Safe pitch language keeps the different benefits separate

| Defensible wording | Wording to avoid |
|---|---|
| “Bounded real trials and reproducible comparisons govern earned authority.” | “Every strategy earns the rest,” “proven skill,” or “guaranteed active alpha.” |
| “Signed actions can be executed by anyone within enforced bounds, with funded observation/execution.” | “No keepers needed,” “gas-free,” or “MEV-proof.” |
| “A defined conditional-null test can bound one false evidence crossing; continuing exposure limits remain.” | “A bad/malicious manager has only 1/M chance of takeover,” or “promotion certifies future safety.” |
| “Notice allows exit into actual recoverable assets; defined collateral covers specified losses up to its funded cap.” | “Opt out and remain on v1,” “always exit at true/fair dollar value,” or “bond-insured against all losses.” |

## Conclusion

Next establish a **funded, intelligible depositor–curator–deployer contract**. Judge discovery by useful decisions and total cost; judge promised outperformance by a complete held-out investor ledger. Canary can be compelling UHI11 accountability even when passive remains in control. It becomes a business only when someone prefers and funds that outcome over the simpler alternative.

## Source and evidence ledger

Online sources below were inspected by the supporting researchers on **2026-11-19**. Commit/version dates identify the reviewed snapshot, not deployment or publication of every contained feature. “Primary fact” means a guide, code path, paper, or official documentation supports the specified claim; it does not mean Canary realizes it. All local line locators refer to files as reviewed. The four notes linked below provide the detailed research trail; their repository simulations remain reported, not reproduced.

### Supplied guides and local evidence

| Source/date and direct link | Exact locator and evidence classification |
|---|---|
| [UHI11 theme LMS copy][theme] · supplied cohort guide | Absolute path: `/Users/mac/Downloads/UHI11 Hookathon Theme Brainstorming (LMS Copy).txt`. **Primary guide fact:** §02:15–28 theme/problems; §03:34–42 examples; §05:71–89 following/allocation/exit; §07:118–135 fees/shadow/capacity; §09:164–185 directory/signed bounds/record/succession; §11:224–235 recommendations. Directory “zero matches” is guide-reported, not global prior-art proof. |
| [UHI11 guidelines LMS copy][guidelines] · supplied cohort guide | Absolute path: `/Users/mac/Downloads/UHI11 Hookathon Guidelines Slides (LMS Copy).txt`. **Primary guide fact:** §04:50–58 progress/final process; §05:65–85 qualifications; §06:93–107 weights; §08:137–141 built integrations/testnet exception; §09:148–155 pitch. Final submission is December 3, 11:59pm PST—not the theme's December 11 Test Day. |
| [Canary proposal][idea] · 2026-11-16, updated 2026-11-18 | `UHI11_CANARY_IDEA.md:3,16–43,69–81`. **Proposal/source fact:** sleeves, intents, three comparators, fee/succession/exit, open funding. Older AIMD/endpoint text is stale, not an instruction to restore it. |
| [Round 2 including late Round 3][round2] · 2026-11-18 | `research/CANARY_RESEARCH_ROUND2.md:9–17,39–57,59–94,124–153,181–216`. **Repo-reported simulations:** returns, promotion counts/timing, bootstrap, gas, stops, pool regimes. “Holds”/“structural” labels are not independent proofs or universal findings. |
| [Judge replay][replay]; [novelty/baseline note][novelty] · 2026-11-18 / 17 | `research/CANARY_JUDGE_REPLAY.md:99–107,145–163,278–291`; `research/CANARY_NOVELTY_WRITEUP.md:56–66,87–95`. **Source policy/report:** guarantee corrections, all-pool direction, candidate-only cap, unpaid static lane. Earlier protection comparison excludes incentive fees and is not passive-relative net product validation. |
| [Judge][judge], [pipeline][pipeline], [persistence][persist] · inspected 2026-11-19 | `research/lab/real/pools/judge.py:18–23,53–58,94–119,190–221,351–381,451–469`; `pipeline.py:13–32`; `persist.py:5–20`. **Methodology facts from reading:** synthetic marking, included costs/dilution, full-only benchmark, uncapped pipeline, retrospective label, configuration transfer. No rerun. |
| [Maths][maths], [proofs][proofs], [math source][canary-math], [hook definitions][hook] | `research/CANARY_MATHS.md:3,9–16`; `CANARY_PROOFS.md:3,9–18,25–29` (2026-11-16, superseded in part); `canary/src/CanaryMath.sol:19–36,73–88`; `CanaryHook.sol:235–261,335–417`. **Proposed identities/semantics**, not security or maturity findings. Current-rule qualifications and counterexamples are **deductions** in [guarantee research:84–407,567–642][risk-note]. |
| [Economic research][econ-note], [theme/product research][theme-note], [guarantee research][risk-note], [prior-art research][prior-note] · 2026-11-19 | `research/research_notes/Canary concept validation and improvements/`: four new notes. **Synthesis/deduction/proposal/open questions:** exact comparator mismatch; accounting/hedge/capacity distinctions; tail/allocation counterexamples; paid demand unestablished; integration prerequisites. [Learning path][learning] and [old coverage][coverage] supply additional source chronology, not authoritative verdicts. |

### Primary external sources and reproducible snapshots

| Source/version date | Direct evidence and scope |
|---|---|
| **LVR** · arXiv v6 posted 2026-08-20; manuscript current version 2026-05-03 | [Full paper][lvr], Theorem 1/Eq.13, §5.2, §§7.4–7.5. **Primary theoretical fact:** exposure/residual decomposition and hedge-friction caveats under model assumptions, not Canary alpha. |
| **FLAIR** · v1, 2023-06-15 | [Working paper][flair], §2.3/Eq.3. **Primary model fact:** LP competition/new-liquidity denominator and fee capture versus profitability. |
| **SAVI; bounded-mean betting** · v2 2023-06-17; v7 2022-08-25 | [SAVI][savi], §§2.2–2.5,6.4; [betting paper][betting-paper], §4. **Primary statistical theory:** test-supermartingales, predictable admissible bets, optional looks versus e-hacking. Live conditional assumptions are **open**. |
| **Uniswap v4 core** · commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6`, 2026-10-23 | [Position][position], [StateLibrary][state] (147–155,230–241,298–322), [Pool][pool] (206–236), [PoolManager][manager] (104–113,145–183), [PoolKey][poolkey]. **Primary code facts:** fee arithmetic/donations, owner/salt identity, current-price removal, settlement and pool identity. [Hooks docs][hooks-doc] (undated) establish attachment/routing boundaries. |
| **AgentFloat** · commit `8981efb002b9be42b19d3dfd9c9e36c05fc01d9b`, 2026-06-19 | [FloatVault][floatvault], 69–88,128–143,157–218; [README][float-readme], especially 291–307. **Primary source facts:** score posting, promotion/override, active funding/transfer. Deployment/settlement status is **self-reported, not explorer-verified**. |
| **Yearn** · vault commit `f449264ff4f8bebe9a6bf72e43095304fdf101b8`, 2026-10-22; periphery `672de1c98450ab4485fd0da1f5d3d47dc97500b8`, 2026-11-11 | [VaultV3][yearn-vault], 1180–1205; [DebtAllocator][yearn-allocator], 211–222,440–507. **Primary code facts:** valuation/report and authorized target/max allocation. |
| **Morpho V2** · commit `2492b8d386257558ae7c4a7f47b7665a86474542`, 2026-11-18 | [VaultV2][morpho], 534–558,625–653; [README][morpho-readme], 57–69,118–123. **Primary code/docs:** risk caps, adapter assets/fees, in-kind routes and adapter-dependent conditions. Allocation checks are not continuous liquidation. |
| **Arrakis docs** · commit `46d63e1e5a0504c1803cd691d7ab57c7ff58fb56`, 2026-05-21 | [Oracle methodology][arrakis-oracles], 25–38; [private/public ownership][arrakis-private], 17–25; [v4 module][arrakis-module], 6–12,287–363,428–524. **Primary documentation facts:** checks, NFT ownership/creation and module interface. Actual implementation/bytecode/ABI compatibility was **not verified**. |
| **Aera V3** · commit `93ce6bea29c0b0da154bf70f035e6843421ca556`, 2026-09-11 | [BaseVault][aera], 126–150,523–534. **Primary code facts:** guardian batches and protocol whitelist prerequisite; no verified Canary integration. |
| **Derive / Smilee** · undated docs, inspected 2026-11-19 | [Derive fees][derive-fees], performance/benchmark/settlement sections; [perpetuals][perpetuals], [products][products]; [Smilee payoff][smilee-payoff] and [fees][smilee-fees]. **Primary documentation facts:** benchmark HWM, hedge financing/collateral, relative versus total performance, LP-fee attribution correction. Not contract/deployment verification. |
| **Charm Alpha Vault** · commit `774960877e122da12015878ee3a03dfa58536968`, 2021-10-19 | [AlphaVault][charm], 213–246,558–565. **Primary code facts:** v3 proportional exit and strategy change; not a survey of Charm's complete 2026 scope. |
| **Uniswap public dynamic-fee hooks** · commit `e354058156f8f4f1aff1594a932513e7064956c7`, 2026-11-05 | [VolatileFeeCalculation][volatile], 77–110; [dynamic-fee docs][dynamic-doc] (undated). **Primary code/docs:** existing fee-policy patterns and creation-time capability. Canary policy gains remain **repo-modeled/open**, not proven live uplift. |
| **Chainlink documentation** · commit `805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9`, 2026-11-18 | [Overview][chainlink-overview], 150–172; [feed selection][chainlink-selection], 251–271; [public directory][feeds], mutable metadata fetched 2026-11-19. **Primary documentation/configuration facts:** update triggers, arrival/freshness caveats, wrapper identity. No SLA, observed round-age, or “true price” inference. |

[theme]: <file:///Users/mac/Downloads/UHI11%20Hookathon%20Theme%20Brainstorming%20%28LMS%20Copy%29.txt>
[guidelines]: <file:///Users/mac/Downloads/UHI11%20Hookathon%20Guidelines%20Slides%20%28LMS%20Copy%29.txt>
[idea]: ../../UHI11_CANARY_IDEA.md
[round2]: ../CANARY_RESEARCH_ROUND2.md
[replay]: ../CANARY_JUDGE_REPLAY.md
[novelty]: ../CANARY_NOVELTY_WRITEUP.md
[maths]: ../CANARY_MATHS.md
[proofs]: ../CANARY_PROOFS.md
[learning]: ../CANARY_LEARNING_PATH.md
[coverage]: ../UHI11_GUIDE_COVERAGE_AND_NEXT_IDEAS.md
[fee-policy]: ../CANARY_FEE_POLICY_DESIGN.md
[judge]: ../lab/real/pools/judge.py
[pipeline]: ../lab/real/pools/pipeline.py
[persist]: ../lab/real/pools/persist.py
[canary-math]: ../../canary/src/CanaryMath.sol
[hook]: ../../canary/src/CanaryHook.sol
[theme-note]: ../research_notes/Canary%20concept%20validation%20and%20improvements/theme_and_product.md
[econ-note]: ../research_notes/Canary%20concept%20validation%20and%20improvements/economics_and_benchmarks.md
[risk-note]: ../research_notes/Canary%20concept%20validation%20and%20improvements/guarantees_risk_and_oracles.md
[prior-note]: ../research_notes/Canary%20concept%20validation%20and%20improvements/prior_art_architecture_and_scope.md
[lvr]: https://arxiv.org/html/2208.06046v6
[flair]: https://arxiv.org/html/2306.09421v1
[savi]: https://arxiv.org/html/2210.01948v2
[betting-paper]: https://arxiv.org/html/2010.09686v7
[position]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Position.sol
[state]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/StateLibrary.sol
[pool]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol
[manager]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/PoolManager.sol
[poolkey]: https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/types/PoolKey.sol
[hooks-doc]: https://docs.uniswap.org/contracts/v4/concepts/hooks
[floatvault]: https://github.com/ronkenx9/agentfloat-hook/blob/8981efb002b9be42b19d3dfd9c9e36c05fc01d9b/contracts/src/FloatVault.sol
[float-readme]: https://github.com/ronkenx9/agentfloat-hook/blob/8981efb002b9be42b19d3dfd9c9e36c05fc01d9b/README.md
[yearn-vault]: https://github.com/yearn/yearn-vaults-v3/blob/f449264ff4f8bebe9a6bf72e43095304fdf101b8/contracts/VaultV3.vy
[yearn-allocator]: https://github.com/yearn/vault-periphery/blob/672de1c98450ab4485fd0da1f5d3d47dc97500b8/src/debtAllocators/DebtAllocator.sol
[morpho]: https://github.com/morpho-org/vault-v2/blob/2492b8d386257558ae7c4a7f47b7665a86474542/src/VaultV2.sol
[morpho-caps]: https://github.com/morpho-org/vault-v2/blob/2492b8d386257558ae7c4a7f47b7665a86474542/src/VaultV2.sol#L534-L558
[morpho-readme]: https://github.com/morpho-org/vault-v2/blob/2492b8d386257558ae7c4a7f47b7665a86474542/README.md
[arrakis-oracles]: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/text/arrakisModular/priceOracles.md
[arrakis-private]: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/text/arrakisModular/architecture/metaVaults.md
[arrakis-module]: https://github.com/ArrakisFinance/arrakis-docs/blob/46d63e1e5a0504c1803cd691d7ab57c7ff58fb56/src/text/arrakisModular/technicalReference/modules/implementations/abstract.UniV4StandardModule.md
[aera]: https://github.com/aera-finance/aera-contracts-public/blob/93ce6bea29c0b0da154bf70f035e6843421ca556/v3/src/core/BaseVault.sol
[derive-fees]: https://docs.derive.xyz/vaults/fees
[perpetuals]: https://docs.derive.xyz/perpetuals
[products]: https://docs.derive.xyz/supported-products
[smilee-payoff]: https://smilee-finance.gitbook.io/arbitrum-docs/impermanent-gain/earn/payoff-apy-and-performance
[smilee-fees]: https://smilee-finance.gitbook.io/arbitrum-docs/protocol-design/fees
[charm]: https://github.com/charmfinance/alpha-vaults-contracts/blob/774960877e122da12015878ee3a03dfa58536968/contracts/AlphaVault.sol
[volatile]: https://github.com/Uniswap/v4-hooks-public/blob/e354058156f8f4f1aff1594a932513e7064956c7/src/volatile/libraries/VolatileFeeCalculation.sol
[dynamic-doc]: https://docs.uniswap.org/contracts/v4/concepts/dynamic-fees
[chainlink-overview]: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/overview.mdx
[chainlink-selection]: https://raw.githubusercontent.com/smartcontractkit/documentation/805757ca9294eb1fa14bf9e4b6b3ae66bd03b5f9/src/content/data-feeds/selecting-data-feeds.mdx
[feeds]: https://reference-data-directory.vercel.app/feeds-mainnet.json
