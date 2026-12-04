# Canary theme fit and product coherence

As of **2026-11-19**. This is an idea-level review, not an implementation-readiness grade, security audit, or deployment recommendation. No simulations or tests were rerun. No project files were changed.

Evidence labels used below:
- **Source fact:** what an opened guide, document, or source-code definition actually says; not proof that a proposed feature works.
- **Repo-reported simulation:** results reported by the project, not independently reproduced here.
- **Deduction / recommendation:** my reasoning from those sources, not a user decision.
- **Unknown:** no substantiation in the material opened for this review.

Opened material, with citation keys and precise reading scope:
- **B:** `/Users/mac/Downloads/UHI11 Hookathon Theme Brainstorming (LMS Copy).txt`, **all lines 1–250**.
- **G:** `/Users/mac/Downloads/UHI11 Hookathon Guidelines Slides (LMS Copy).txt`, **all lines 1–173**.
- **I:** `/Users/mac/Work/atrium-hack/UHI11_CANARY_IDEA.md`, **all lines 1–81**.
- **L:** `/Users/mac/Work/atrium-hack/research/CANARY_LEARNING_PATH.md`, **all lines 1–261**.
- **R:** `/Users/mac/Work/atrium-hack/research/CANARY_RESEARCH_ROUND2.md`, **all lines 1–216, including late Round 3**.
- **J:** `/Users/mac/Work/atrium-hack/research/CANARY_JUDGE_REPLAY.md`, **all lines 1–291**.
- **N:** `/Users/mac/Work/atrium-hack/research/CANARY_NOVELTY_WRITEUP.md`, **all lines 1–95**.
- **C:** `/Users/mac/Work/atrium-hack/research/UHI11_GUIDE_COVERAGE_AND_NEXT_IDEAS.md`, **all lines 1–92**.
- **H:** `/Users/mac/Work/atrium-hack/canary/src/CanaryHook.sol`, **lines 190–434**, plus a targeted symbol search. Read only to clarify the intended accounting, ownership, and promotion semantics.
- **README:** `/Users/mac/Work/atrium-hack/canary/README.md`, **all lines 1–20**.
- **U:** Uniswap's primary [v4 hooks documentation](https://docs.uniswap.org/contracts/v4/concepts/hooks), fetched in full on 2026-11-19. The page explicitly covers pool creation, immutable hook attachment, and lack of guaranteed frontend routing.

The LMS copies are the primary supplied evidence for this cohort's theme and rubric. Their historical-directory and differentiation claims are **statements made by the guide**, not an independently verified survey of all DeFi.

## 1. How closely does Canary follow the actual UHI11 guides, and what does the rubric reward?

### Takeaway

**The central idea closely follows UHI11, particularly performance-gated capacity, curator accountability, and exit-protected following.** It is not necessary to cover every prompt or white space. The principal weakness is not missing theme features: it is whether the chosen performance measure produces the benefit the intended depositor thinks they are buying.

### Cited Findings

**Examples versus requirements.** The theme is “Make Uniswap the home of curated liquidity”; it explicitly welcomes curators and automated strategies managing and rebalancing through hooks. The four numbered families are called **“Official Prompt Examples”**, and their deep dives are illustrations, not a pass/fail feature checklist. The white-space list is inspiration based on a directory search. The submission guide separately permits a builder's own idea or inspiration from Request for Hooks. [B, lines 15–42][B]; [B, lines 164–185][B]; [G, lines 20–28][G]

**The actual win condition** is “Pair automation with accountability”: automated management, verifiable curator performance, and LP exit rights. “Real curator & ALM integrations” is an **aim-for recommendation**, not an entry requirement; even the guide's “close to guaranteed differentiation” is not a guarantee of winning. [B, lines 224–235][B]

#### Five open problems: direct, partial, or absent

| Guide problem | Canary's alignment at the idea level | Important boundary |
|---|---|---|
| **01: Passive positions drift out of range and stop earning.** | **Partial.** Strategy sleeves can contain active management, but Canary's distinctive mechanism evaluates and limits managers rather than supplying a universally profitable rebalancer. | Staying passive or declining to promote can be correct. Do not equate fewer out-of-range hours with higher depositor returns. [B:19–20][B]; [I:16–24][I]; [R:185–199][R] |
| **02: External ALM wrappers add trust and gas overhead.** | **Direct architectural response, partial economic response.** Hook-owned positions and enforced signed actions put management constraints in the pool's hook. | Off-chain expertise, reference prices, and execution/checkpoint liveness still exist. Native placement does not establish lower gas or eliminate every trust assumption. [B:21–22][B]; [I:17–18][I]; [R:61–94][R]; [H:274–297][H] |
| **03: Depositors cannot verify manager track records on chain.** | **Direct/core.** Comparable sleeve scores and receipts are central to the pitch. | An auditable hedged score is not automatically an auditable improvement in an unhedged customer's wealth, nor evidence of portable skill at larger AUM. [B:23–24][B]; [I:12,19,24][I]; [R:185–203][R] |
| **04: Predictable keeper rebalances are front-runnable and costly.** | **Partial.** Signatures eliminate executor discretion; bounded actions can limit value leakage. | Signatures do not make pending targets private or prove sandwich immunity. Later checkpoint research explicitly relies on paid `poke()` execution. [B:25–26][B]; [H:264–297][H]; [R:78–94][R] |
| **05: Curator fees and upgrades are bespoke, with no shared standard.** | **Direct concept, partial ecosystem claim.** Benchmark-relative HWM fees, receipts, and notice-based succession form a reusable business layer. | A proposed schema is not an adopted standard; the fee definition is itself inconsistent across the notes. [B:27–28][B]; [N:29–36][N]; [I:21–24,35][I]; [H:335–375][H] |

#### Sixteen prompt examples: no stale coverage tally

The classifications below assess the **current concept**, not code completion. “Direct” means the central mechanism matches the example's principle; it does not mean every detail of that example has been adopted.

| Prompt example | Fit | Reason / exact distinction |
|---|---|---|
| **01.01 Strategy allowlist vault / timelock** | **Partial** | Hook-controlled admission and notice-based succession are related. Permissionless candidate registration with a bond is not an allowlist of strategies updated by curators. [B:51–54][B]; [H:213–221,364–375][H] |
| **01.02 Credentialed LP pools** | **Absent** | No central requirement for token/NFT/attestation-gated depositors. Not a reason to add it. [B:55–58][B]; [I:16–24][I] |
| **01.03 Risk-tiered share classes** | **Partial/proposed** | Later notes describe low-cap “hedged-judged” and higher-cap “plain-judged” deployments. A scoring label is not an actual hedge, and their payoff rules remain unresolved. [B:59–62][B]; [J:135–143][J]; [R:194–199][R] |
| **01.04 Token-voted strategy switch** | **Absent by design** | Performance-based succession substitutes for shareholder elections; no need to add a token vote. [B:63–66][B]; [I:20–21][I]; [H:354–375][H] |
| **02.01 Follow-the-manager vaults** | **Direct principle; partial exact journey** | Depositors entrust management to curators. But the current deposit definition buys pool-wide shares, not a subscription to one named manager's sleeve. [B:71–77][B]; [L:13–18][L]; [H:235–260][H] |
| **02.02 Manager elections and auctions** | **Absent by design** | A wealth rule and promotion notice are neither an election nor an auction. [B:78–81][B]; [H:354–375][H] |
| **02.03 Multi-manager allocator** | **Direct principle** | Concurrent sleeves earn different capital limits based on relative performance. Specify separately how actual balances get moved toward those limits. [B:82–85][B]; [L:13–31][L]; [H:402–417][H] |
| **02.04 Exit-protected following** | **Direct/core** | In-kind exit is intended to remain available without curator cooperation or a reference-price read. It does not mean guaranteed dollar value or a loss-free exit. [B:86–89][B]; [H:247–261][H] |
| **03.01 Oracle-triggered re-ranging** | **Partial** | Off-chain curators can sign rebalances that the hook executes; oracle checkpoints govern assessment. That is not the example's autonomous `afterSwap` range re-centering. [B:97–100][B]; [H:274–297][H]; [R:80–94][R] |
| **03.02 Volatility-adaptive width** | **Partial/strategy plug-in** | It can be a curator strategy, but is not the core product and is not supported as a winning family by the late research. [B:101–104][B]; [I:45][I]; [R:190–194][R] |
| **03.03 Out-of-range yield parking** | **Absent** | External lending is not necessary to the selection/accountability concept. [B:105–108][B]; [README:19][README] |
| **03.04 MEV-aware rebalance execution** | **Partial** | Atomic, bounded intent execution is relevant, but it is not the same as proving a callback/batch/time-sliced move cannot be sandwiched. [B:109–112][B]; [H:274–297][H] |
| **04.01 HWM performance fees** | **Direct** | Canary proposes a stricter, benchmark-relative form of the guide's HWM business layer. The guide's example uses previous peak share price; relative excess is Canary's choice. [B:120–123][B]; [I:22,35][I]; [H:343–352][H] |
| **04.02 Shadow-mode backtesting** | **Partial** | Passive twins are counterfactual benchmarks, while the candidate uses a small amount of real capital. This is not a candidate running with zero real capital before admission. [B:124–127][B]; [I:17–19][I] |
| **04.03 Streaming pay and clawback** | **Absent from the restrained current core** | Older notes mention it; the README excludes it and the current fee definition mints shares at settlement. Do not count a bond slash as the same thing as a streaming-fee clawback. [B:128–131][B]; [I:22][I]; [README:17–19][README]; [H:343–357][H] |
| **04.04 Performance-gated capacity** | **Direct / strongest fit** | A strategy's AUM limit grows with measured comparative returns, limiting initial exposure. This is already a guide example, so the general idea is not itself a novelty claim. [B:132–135][B]; [I:3,17][I]; [H:354–356,409–417][H] |

#### Four white spaces

| White space | Alignment | What not to overclaim |
|---|---|---|
| **01 Signed-intent rebalancing** | **Direct.** EIP-712 curator authorization, hook verification, bounded execution by anyone. | The older coverage document says “no,” which is contradicted by the idea and current intent definition. “No trusted keeper” is about authorization, not a promise that no external actor or payment is needed. [B:170–173][B]; [C:28,43][C]; [I:18][I]; [H:264–297][H]; [R:80–94][R] |
| **02 Bounded curator permissions** | **Direct principle.** Signed leakage limits, epoch allowances, and capital limits constrain authority. | The guide's specific tick-shift, percent-moved, and approved-pool bounds are examples, not a mandatory catalogue; the current concept should disclose its actual bounds instead. [B:174–177][B]; [H:274–294,409–417][H] |
| **03 On-chain curator track record** | **Partial to the full example, direct to the objective.** Scores and receipts support independently indexed records. | Receipts are not yet a complete, standardized registry of realised fees, IL, drawdown, identity, and strategy versions. Nor does a leaderboard alone validate investor value. [B:178–181][B]; [N:32–36][N]; [H:296,359,383–384][H] |
| **04 Strategy version migration** | **Direct concept; transition semantics need clarification.** Notice, opt-out, and no withdraw/redeposit support same-vault succession. | This is not migration to a different hook/pool. A role/cap change also does not instantaneously reposition all economic capital into the winning strategy. [B:182–185][B]; [I:21][I]; [H:364–375][H]; [U][U] |

**Correction to old coverage claims:** Do not reuse “8 of 16 / 3 of 4.” The coverage note both omits signed intents and says Canary does not execute rebalances, while the idea and current intent interface expressly do. Conversely, a small funded candidate is not exact shadow mode, and receipt emission is not the entire registry example. Counting partially overlapping illustrations is less meaningful than showing the core causal chain. [C, lines 19–35][C]; [I, lines 17–24][I]; [H, lines 264–297][H]

### Inferences

**The correct theme pitch:** “Professional strategies earn bounded authority from an auditable comparative record, while depositors retain exit rights.” This is more faithful to the guide than bolting on every automation, fee, governance, or lending example. The theme does not require Canary itself to invent a winning rebalancing strategy. However, “automated management” should be explained as deterministic policy plus signed strategy actions and permissionless execution—not misrepresented as autonomous, keeper-free operation. [B:17,234–235][B]; [R:80–94][R]

#### Improve the idea under the real rubric—without assigning a judge score

| Criterion and actual weight | Idea-level improvement | What is not required merely to strengthen this idea |
|---|---|---|
| **Original Idea — 30%** | State the contribution narrowly: paired, pool-local evaluation of strategy versions linked to earned authority, payout, and depositor succession. Explain why this differs from discretionary debt allocation or a consecutive-win counter. Do not claim “first performance-gated capacity” or rely on a directory's zero matches as proof of global novelty. [G:93–95][G]; [B:132–135,168][B]; [N:5–8][N] | More guide items, a token, or an unverified first-ever claim. |
| **Unique Execution — 25%** | Make the economic architecture distinctive and comprehensible: which mandate is followed; which benchmark controls capacity and fees; what is automatic; who executes; and exactly what changes at promotion. A consistent user contract matters more than a feature pile. [G:96–98][G]; [H:335–375][H] | A sponsor integration or frontend. They are possible routes to distinctiveness, not mandatory routes. |
| **Impact — 20%** | Identify a real buyer and a net benefit versus the simpler passive baseline. Validate the willingness to pay for protected experimentation or manager selection, including the cost of trials and a new pool's liquidity/flow bootstrap. [G:99–101][G]; [R:194–203][R]; [U][U] | Assuming every compatible pool contains alpha or importing historical fee revenue into a new pool's business case. |
| **Functionality — 15%** | At this stage, outline one complete, consistent lifecycle—including the no-winner, delayed-execution, and post-promotion cases. Later judges assess how the hook works as outlined; that does not justify grading exploratory code as production-ready today. [G:102–104][G] | A production/security/deployment checklist as a substitute for deciding the product. |
| **Presentation Pitch — 10%** | Explain one buyer, one benchmark, one small trial, one failure, one succession decision, and one independent exit. Separate historical/repo-simulated outcomes from a proposed product. [G:105–107,148–155][G] | A grand leaderboard or elaborate test UI. |

**Optional versus mandatory:** The actual qualification guide requires a valid v4 hook or direct interface, newly written workable code, a public/pre-cleared repo, originality/credit, the relevant returning-team condition, partner disclosure, a suitable explainer, and tests **or** a functioning frontend. It explicitly allows “No partner integrations,” says a frontend is not required, and says testnet deployment is not mandatory. These are eventual submission conditions, not current idea-readiness scores. [G, lines 65–85,115–121,137–141][G]

### Gaps

- The copied guide's “759 submissions,” white-space search, and “guaranteed differentiation” language were not independently re-audited. They establish what the theme guide says, not exclusive novelty or a winning probability. [B:138–168,230–235][B]
- Sponsor-specific prizes may have their own criteria; the general submission guide points to a separate sponsor page. No sponsor requirements were imported into this idea review. [G:121][G]
- “Verifiable performance” still needs a product definition that an intended depositor accepts. The guide cannot resolve Canary's raw-versus-hedged benchmark decision. [R:194–199][R]

## 2. What is the coherent current concept, and which product claims contradict one another?

### Takeaway

The coherent core is **an opt-in, one-pool curated-liquidity mandate with isolated strategy trials, earned capacity, bounded signed actions, comparative receipts, and notice-based succession with independent exit**. The latest evidence supports investigating this as manager-accountability/discovery infrastructure, but not promising active outperformance to unhedged depositors. Several documents still describe mutually incompatible benchmark, fee, share-class, and promotion policies.

### Cited Findings

#### Best current reconstruction—not a new decision

1. **One pool, pooled depositor capital, multiple strategy sleeves.** A newcomer is entitled to a small trial allocation around `w0 = 1%`, potentially lower under the stress cap. The incumbent gets residual capacity. The current deposit/exit definitions are pool-wide, not sleeve subscriptions. [L:13–18,27–35][L]; [H:235–260,402–417][H]
2. **Off-chain expertise, bounded on-chain authority.** The curator signs EIP-712 operations; anyone can execute them. Pool positions are hook-owned, with per-action/epoch leakage allowances and candidate capital limits. [I:17–18][I]; [H:264–297][H]
3. **The stated skill score is hedged excess over the best of the incumbent, full-range twin, and fixed entry-range twin.** The current source definition uses that comparison for candidate wealth and for HWM dollar-excess fees; the incumbent's fee comparison omits comparing it against itself. [I:19][I]; [H:335–356][H]
4. **Capacity is now betting wealth, not AIMD.** The updated header and later research specify `W' = min(M, W × max(0, 1 + κx))`, with stress-capped capital and a separate promotion counter. The statistical claims have conditions and do not certify absence of future tail risk. [I:3][I]; [J:99–107][J]; [H:354–356,409–417][H]
5. **Promotion means changing incumbent status and permitted capital after notice.** The source flips the incumbent ID, resets wealth counters, and returns the old incumbent to candidate status; it does not move liquidity at that instant. Subsequent capital deployment is a distinct economic step. [H:364–375][H]
6. **Latest checkpoint design is permissionless but externally serviced.** Round 2/3 recommends recording feed rounds cheaply, then fee-funded `poke()` checkpoints within roughly five minutes, with a six-hour backstop. This supersedes a literal “no keeper” operational story. [R:59–94][R]
7. **Broad pool scope remains an owner choice in the notes.** The scope decision explicitly includes all pools; lack of winners means the incumbent can remain. Later research adds liquidity/revenue adequacy questions, not a mandate to restrict the product to the two WBTC pools. [J:278–287][J]; [R:181–183,205–216][R]
8. **Late Round 3 reopens the depositor promise.** It describes persistent hedged edge, generally negative forward raw excess for active families, a noisy per-epoch raw gate, and three alternatives, expressly requiring a decision. “Decided” in an earlier research heading does not settle this new conflict. [R:185–199][R]

#### The economically decisive late evidence

All results in this paragraph are **repo-reported simulations**, not findings independently reproduced here:
- The carried configurations retain hedged edge in **45 of 58** winner cases; reported median next-window hedged excess is **+4.2% APR**. [R:187–189][R]
- Reported next-window raw excess medians are **−10.4% APR** for re-centering, **−12.9%** for range-order strategies, **−16.2%** for trend, and **−42.5%** for volatility scaling. Only wide static configurations are near zero or better in that comparison. [R:190][R]
- Selecting prior-window hedged winners with raw excess above the previous gate does not solve future raw outcomes: that group reports a **−6.5% APR** next-window raw median. [R:191][R]
- The reported end-to-end `M = 50` pipeline produces **10 promotions among 260 candidates**, nine classified as true hedged winners and one false, at a median day **160**. The note explicitly rejects its short post-promotion annualisation as useful evidence. [R:192][R]

**Meaning:** discovering relative hedged skill may be real; delivering that result to an unhedged depositor is a different claim. The note's own conclusion is that the current per-epoch dual gate is not a substitute for resolving that distinction. [R:194–199][R]

#### Contradiction and unresolved-decision ledger

| Issue | Conflicting statements / precise evidence | Product decision needed |
|---|---|---|
| **AIMD versus betting** | Idea header adopts betting, while mechanism step 4, maths, and architecture still say AIMD. [I:3,20,33,41][I] | Treat betting as the latest research proposal and remove AIMD from the canonical explanation later. Do not mix the two rules' incentives or proofs. |
| **Daily endpoint versus feed-checkpoint judge** | Older idea update calls endpoint scoring the right method; later replay says it cannot see many hedged winners and moves to feed checkpoints. Latest checkpoint research then moves execution to delayed `poke()`. [I:80][I]; [J:55–58,83–97][J]; [R:80–94][R] | Fix what return is being measured, sampling policy, accepted observation delay, and cost payer. “The on-chain judge” is not one unchanged measurement throughout these notes. |
| **Full-twin discovery numbers versus triple-benchmark policy** | Round 2's “winner” definition is excess over the **full-range twin**. The stated product and current definition demand excess over **max(incumbent, full twin, own range twin)**. [R:17][R]; [I:19][I]; [H:335–340][H] | Do not translate all reported full-twin winners into fee/capacity-eligible Canary curators. Re-evaluate the chosen policy and distinguish diagnostics from the admission rule. |
| **Static range as unpaid baseline versus promoted curator** | Novelty note makes static changes a free configuration lane and says no stable curator earns capacity against its own static twin. Round 3 suggests static-range promotion on WBTC as a robust lead. [N:89,91–95][N]; [R:197–199][R] | Choose whether static range selection is baseline configuration or compensated expertise. Under an exact matching static twin, a static strategy has no positive dynamic excess to earn promotion. These stories cannot both hold unchanged. |
| **“Plain-judged” versus hedged score plus raw filter** | Replay calls two deployments “hedged-judged” and “plain-judged,” differentiated by caps/floors/budget. Current `_excess` and fee/wealth updates remain hedged; the raw floor only increments the promotion counter. [J:135–143][J]; [H:335–356][H] | A raw gate is not a raw capacity/fee score. Define an actual plain mandate, or stop calling the parameter variant plain-judged. |
| **“Hedged” class versus an actual hedge** | Learning describes the return one would earn with continuous hedging. Round 3 explicitly says spot inventory matching is not a hedge and does not convert hedged winners to raw winners. [L:22–25][L]; [R:194,198][R] | Describe this as **hedged-scored** unless the intended depositor really hedges the exposure difference, at measured cost. Do not sell a hedge that the product does not provide. |
| **Relative NAV HWM versus cumulative scored-dollar HWM** | Idea uses `r = NAV/share ÷ twin index`; current settlement accumulates `g = epoch NAV × hedged excess`, tracks its peak, and mints fee shares. [I:22,35][I]; [H:343–352][H] | Select one economic fee definition, including benchmark, cash flows, crystallisation, capital changes, and role/version changes. They are not interchangeable descriptions. |
| **“Only paid for what passive would not earn” versus paying a raw laggard** | The source fee calculation uses hedged excess; the raw promotion gate is a later separate condition. Round 3 says many such winners are raw losers. [H:346–356][H]; [R:190–194][R] | Capacity, fee eligibility, and user-visible performance should follow the declared mandate. Benchmark-relative fees during absolute losses can be legitimate, but require explicit acceptance—not a hidden hedge assumption. |
| **Re-keying versus economic migration** | Idea says re-key authority so no liquidity moves; current promotion changes role/cap, with positions untouched. [I:21][I]; [H:370–375][H] | Explain the transition from current positions to the winner's desired positions: funding, bounds, timing, and what a non-exiting LP owns throughout. Do not call a cap update an instantaneous portfolio conversion. |
| **Candidate protection versus incumbent protection** | Stress cap and permissionless stop are explicitly candidate-only. Latest notes say the incumbent is the real exposure after promotion. Older scope language says the safety layer still applies while the incumbent holds. [H:321–330,402–417][H]; [J:283][J]; [R:152–153,203][R] | Fix the mandate-level risk envelope after promotion. “Every strategy starts small” is not a lifetime loss guarantee once a strategy receives residual capital. |
| **Evidence multiple versus maximum AUM** | Early `M = 20` implies `w0 M = 20%` before stress caps; later statistical settings propose `M = 50–100`, which with a 1% seed implies 50–100% before other caps. [J:105][J]; [R:43–47,164][R]; [H:409–416][H] | Separate evidence threshold from per-candidate, aggregate-discovery, and incumbent capital budgets. Do not accidentally advertise an old 20% limit while changing the statistical multiple. |
| **All pools versus discovery floor** | Owner scope says no pre-screen by where winners are expected. Later research proposes a revenue/activity floor to exclude a thin series driving false hits. [J:278–287][J]; [R:181–183][R] | Preserve broad compatibility. Ask explicitly whether inadequate observation/funding suspends earning authority, requires sponsorship, or blocks a trial. Do not silently replace all-pool scope with a WBTC-only product. |
| **Automation versus liveness** | Replay says checkpoints need no keeper; later notes choose fee-funded `poke()` within about five minutes. Source lets anyone execute/settle/poke. [J:84][J]; [R:78–94][R]; [H:274–276,313–318,378–379][H] | “Anyone may execute” is an authorization policy, not a service-level commitment. Define incentives and safe behavior when execution is late, absent, or unaffordable. |
| **Who chooses the manager?** | Old coverage says deposit into a sleeve / follow a manager; learning describes pooled multi-curator capital; actual deposit takes no sleeve ID and exit redeems pro-rata across sleeves. [C:19][C]; [L:13–18][L]; [H:235–260][H] | Prefer a clear **pool/mandate subscription** in the core. If manager-specific following is desired, that is a separate entitlement model, not wording to paper over pooled exposure. |
| **Trial funding and curator economics** | Original risk section leaves curator capital versus opt-in depositor money open; registration definition requires a bond while trial income depends on pooled candidate capacity. [I:70][I]; [H:213–243][H]; [R:201–203][R] | Specify who funds the seed, posting/return of the bond, observation costs, strategy operations, and compensation before promotion. A bond is not automatically the trial capital or full insurance. |

**Source chronology matters further:** The late Round 3 addition changes previously “no winner” ETH/WBTC and ETH/DAI classifications to regime-dependent cases. Only ETH/UNI and ETH/USDT remain no-winner 0.3% pools across all three reported windows. Older pool-scope tables must not be quoted as current evidence. [J:231–245,282–284][J]; [R:205–216][R]

The earlier “71 of 109” recovery figure applies to the earlier pool universe. The late addition reports hedged-winner totals **38 / 49 / 47** and oracle counts **23 / 36 / 26** across nine pool types. Do not present the earlier numerator/denominator as if it describes the entire late Round 3 table, and do not conflate these full-twin diagnostic counts with triple-benchmark promotions. [R:113–122,205–216][R]

There is also a small chronology inconsistency: persistence is described as carrying into the next **“contiguous”** window, while the dates show the crash window ending 2026-04-26 and the falling window starting 2026-05-20. This can still test transfer to the next observed regime, but is not uninterrupted chronological continuity. [R:9–13,187][R]

### Inferences

#### Two internally consistent benchmark directions

These are alternatives for an owner decision, **not two features to implement automatically**:

1. **Preserve the dynamic-skill thesis.** Keep the candidate's fixed entry-range twin as a control. Static bands remain unpaid baseline configuration, changed by a declared governance/notice process. Candidates earn capacity and fees only for dynamic improvement beyond the stated controls. This preserves the range-luck/wash-fee rationale, but the pitch cannot then lead with static-band curator promotion. [N:89–95][N]; [J:63][J]; [H:335–352][H]
2. **Compensate useful range selection as managed expertise.** Choose an independently specified, investable benchmark for the depositor mandate and evaluate future net outcomes against it. Static selection can be paid if it genuinely improves that mandate; the candidate cannot choose an artificially easy comparator after observing outcomes. This changes the originality/anti-luck story and requires a different control against manufactured fee performance. It is a product choice, not something the guide requires or forbids. [B:118–135][B]; [N:89–95][N]; [J:60–63][J]

In either direction, decide separately whether the customer's payoff target is raw or hedged. The current per-epoch `max` of benchmark returns is also a demanding hurdle: it can switch comparator each epoch, unlike holding one investable passive policy. Be explicit whether it is an intentionally conservative **skill test**, an actual alternative portfolio the depositor could have owned, or both. That affects capacity, HWM fees, and “excess” marketing. [H:335–352][H]

#### Preserve all-pool scope without pretending all pools are identical

Recommended product vocabulary:
- **Compatibility:** all pool classes may be in scope, with a supported asset/valuation policy and a compatible Canary pool or interface. Uniswap does not let a new hook be attached to an already-created pool; broad scope must not imply retrofitting arbitrary existing pools. [J:278–284][J]; [U][U]
- **Discovery adequacy:** enough observations and a funded measurement/execution budget to make a capacity claim meaningful. The reported ~$1,000/day or ~100 swaps/day separation is a dataset-specific research candidate, not a universal protocol truth. Low activity can mean “insufficient evidence to earn more authority,” rather than “this pool type is banned.” Any admission restriction requires explicit owner approval. [R:181–183][R]
- **Commercial launch priority:** pilot where an actual depositor/deployer/curator trio will participate. Starting with one liquid pool does not abandon all-pool compatibility; filtering the product forever to previously winning token pairs would. [J:278–287][J]

The proposed dynamic fee for low-fee pools is a different depositor benefit. The reported counterfactual makes passive LP economics better but does not create active winners; it is not necessary to prove the curated-selection idea, and it should not be used to conceal an absent active-management benefit. [J:193–215][J]; [R:124–136][R]

#### Minimum concept contract that must be coherent

Before substantial implementation, write down: **whose capital; what entitlement; what target return/exposure; what fixed benchmarks; which costs count; who pays/executes; what capacity means; how actual capital follows it; what gets paid; what successor authority remains bounded; and what happens when there is no winner.** Those are product decisions, not a demand for more engineering artifacts.

A genuinely complete lifecycle is:
`choose mandate → fund baseline → admit bounded trial → observe/score → earn or lose capacity → announce successor → notice/exit → fund successor within ongoing mandate → continue accountability/fallback`.

The successful outcome can be **“no candidate deserves more capital; baseline retained”**, but that has value only if users would otherwise have delegated to worse managers, or pay for reliable selection/rejection. For someone already happy to remain passive indefinitely, adding discovery expense and small candidate losses may be strictly less attractive. This is the strongest economic counterargument to the protection pitch. [N:59–66][N]; [R:194–203][R]

### Gaps

- Which late Round 3 option the owner accepts, if any, is unknown. Earlier “decided” labels and existing parameter names are source material, not a substitute for a new decision. [J:135–143][J]; [R:196–199][R]
- Actual hedge costs, funding/basis risk, operational responsibility, and whether prospective depositors already hedge the relevant exposure difference are unmeasured. A simulated hedged return is not a net executable hedge product. [L:22–25][L]; [R:194–198][R]
- The pool deployer's fixed baseline, responsibility for changing static configurations, successor transition bounds, total discovery budget, and incumbent protections are not one unified product policy in the opened notes. [N:91–95][N]; [R:201–203][R]; [H:364–417][H]
- The thin-pool floor separates one conspicuous outlier in the reported dataset. Its robustness for other pools/chains and the fairness of rejecting or suspending trials are unknown. [R:181–183][R]
- Reported fees from historical pools are not proof that a new Canary-keyed pool attracts the same liquidity or swap flow. The primary docs expressly warn that a hook does not guarantee Uniswap frontend routing. [U][U]

## 3. Who would use and fund Canary, and what should improve before serious implementation?

### Takeaway

Plausible buyers are **LPs who want bounded delegation, curators who want access to larger third-party AUM, and pool deployers who want credible managed liquidity**. Demand is not validated in the opened material. The restrained next step is one explicit mandate and a small, funded discovery/consent journey—not more optional integrations, strategies, share classes, or broad product claims.

### Cited Findings

**Trial economics are weak without a post-trial business case.** The late stress-budget discussion says a tight trial at roughly 0.4% allocation and roughly +4% hedged edge contributes only about **0.016% of pool NAV per year** before the curator's fee share. It explicitly calls the candidate stage evidence gathering, not income. Earlier notes likewise say the ramp pays little and promotion is the incentive. [R:201–203][R]; [I:70][I]

For scale only, **analyst arithmetic, not a measured fee quote**: at an assumed 20% curator share, that example produces about 0.0032% of pool NAV/year in curator fees—about $32/year for a $1M pool—before operating, bonding, and hedging costs. This illustrates why the current trial cannot simply be presumed self-financing. Neither $1M pool NAV nor that fee rate is a newly selected product parameter. [R:203][R]

The same late note reports that promotion is slow and the realized capital benefit arrives at promotion; safe statistical settings promote only a minority of reported winners inside the half-year study. Trial duration, probability of access to meaningful AUM, and the continuing risk envelope are therefore economic terms in the curator offer. [R:43–55,192,203][R]

The Uniswap primary documentation states that a hook is fixed when the pool is created and does **not** guarantee frontend-routed liquidity. A pool-deployer buyer must therefore solve a launch/distribution problem, not just install better manager accounting on any existing pool. [U][U]

#### Concise claim / evidence / confidence table

Confidence here is qualitative and distinguishes documentary certainty from external validation.

| Claim | Evidence type and source | Confidence / limit |
|---|---|---|
| Canary has strong theme fit without implementing all examples. | **Source fact:** performance capacity, following/exit, and automation-accountability are explicit guide directions. [B:71–89,118–135,234–235][B] | **High** about guide alignment; no prediction of a prize. |
| A sponsor integration, frontend, and testnet deployment are not each mandatory. | **Source fact:** “No partner integrations,” tests **or** frontend, and explicit testnet exemption. [G:77–85,137–141][G] | **High** for the general guide; separate sponsor criteria not reviewed. |
| Betting supersedes AIMD in the current research. | **Source fact:** update banner and later rule definitions. [I:3,20][I]; [J:100][J] | **High** about document chronology, not robustness of an implementation. |
| Tested hedged edge does not establish unhedged customer value. | **Repo-reported simulation:** late forward raw-family losses and failed raw filter. [R:185–199][R] | **Strong concern within the reported lab**; real customer results unvalidated. |
| Exact own-range twins exclude an unchanged static strategy from positive dynamic excess. | **Deduction:** if `h_static = h_own_twin`, then `h_static − max(other benchmarks, h_own_twin) ≤ 0`; matches the earlier baseline decision. [H:335–340][H]; [N:89–95][N] | **High under the stated exact-twin definition**. Future range-selection value is a separate policy question. |
| Permissionless signed execution removes trusted authorization, not liveness costs. | **Source fact / deduction:** anyone can execute, while latest policy pays a poker. [H:274–276,378–379][H]; [R:80–94][R] | **High** distinction; future service cost and participation unknown. |
| Trial fees alone are unlikely to finance a professional curator in the stated small-sleeve example. | **Repo arithmetic / deduction:** very small trial contribution and delayed promotion. [R:43–55,203][R] | **Plausible and scale-dependent**, not a universal claim about every pool or manager. |
| Demand from LPs, curators, or pool deployers is validated. | **Unknown:** the opened documents report mechanics and lab research, not interviews, paying users, commitments, or unit-economic quotations. [I][I]; [L][L]; [R][R]; [N][N] | **Not established**. Plausible need is not validated willingness to fund this solution. |
| All-pool compatibility can coexist with insufficient evidence for active discovery in a thin pool. | **Owner-scope source plus deduction:** broad scope and later adequacy findings. [J:278–287][J]; [R:181–183][R] | **Coherent proposed distinction**, subject to explicit owner acceptance of any discovery rule. |

### Inferences

#### Initial users and what each pays for

| Role | Plausible job-to-be-done | Value purchased / potential payer | Strongest contrary argument |
|---|---|---|---|
| **LP / depositor** | Delegate a chosen LP mandate without blindly entrusting the entire position to an unproven manager; retain independent exit. | Net mandate-relevant returns, limited discovery loss, and credible information before accepting succession. Fees and discovery costs ultimately reduce depositor wealth unless sponsored. | “Why not just own the passive baseline, pay no curator, and skip experiments?” For unhedged LPs this is especially strong given the reported active raw losses. [R:190–203][R] |
| **Curator / strategy provider** | Establish a trustworthy record and earn access to external AUM without first winning private trust or building a bespoke vault/distribution stack. | A fair, predictable path to meaningful managed capital and benchmark-consistent fees. The curator may post a bond and pay strategy costs; that is not necessarily funding the entire 1% trial. | “Why lock capital and work for months for tiny fees, uncertain promotion, possible slashing for market losses, and no committed future AUM?” [I:70][I]; [H:213–220,354–357][H]; [R:43–55,203][R] |
| **Pool deployer / liquidity sponsor** | Attract/retain LP capital and make manager transitions credible; distinguish the pool's managed-liquidity mandate. | Reliable mandate management, less bespoke curator accounting, transparent performance, and reduced manager-selection friction. Could sponsor discovery/checkpoints to bootstrap the service. | “Creating a hook pool fragments liquidity and needs actual flow/distribution; an allocator cannot manufacture it.” [B:17,27–28][B]; [U][U] |

These are demand hypotheses, not observed customer preferences. A real professional curator may instead want a private mandate with known AUM; a real LP may value exposure/hedging simplicity more than statistical skill discovery. Those are findings to seek, not objections to assume away.

#### Why would a curator fund months of trial?

Only a credible future business case makes the offer compelling: committed or plausibly obtainable incumbent AUM, clear promotion terms, a funded observation budget, bounded bond exposure, and a benchmark the curator regards as fair. Other possible motives—sponsored research, inexpensive proof-of-track-record, reputational access to other mandates—need direct validation. A curator's own tiny LP return is not equivalent to a management-fee business.

The offer should specify **who supplies trial assets**, not vaguely say “the curator funds trial.” Distinguish:
1. pooled depositor discovery capital;
2. curator's bond and its return/slash rules;
3. costs of computing/signing/executing the strategy;
4. measurement/checkpoint tips;
5. any external hedge and its cost;
6. contingent AUM and fee rights after promotion.

Slashing ordinary market losses, rather than only violating a clearly purchased risk mandate, may deter exactly the skilled managers the product hopes to attract. The current raw-loss freeze/bond event makes this a pricing/incentive question, not merely a technical safeguard. [H:354–357][H]; [R:194–203][R]

#### Ranked improvements before serious implementation

1. **Choose the first depositor and the payoff promise.** Default recommendation: a plain, unhedged mandate should use an explicit raw, net-of-cost investable benchmark for authority and pay; hedged excess can remain diagnostic. If interviews find professional depositors who already hedge the relevant exposure difference, a hedged-scored mandate may instead be the better first product. Do not offer both as vague “risk tiers,” and do not imply a hedge is supplied. The late raw-loss finding is the primary reason this ranks first. [R:185–199][R]
2. **Freeze one benchmark/fee/configuration contract.** Choose dynamic-skill versus compensated range selection; decide whether the incumbent/full/range comparators are controls or an investable benchmark; align score, capacity, HWM payout, and displayed returns. Resolve static baseline versus static promotion explicitly. This matters more than adding integrations or additional curators. [N:89–95][N]; [H:335–356][H]
3. **Keep the risk mandate binding after promotion.** Declare per-candidate and aggregate discovery budgets, lifetime/ongoing authority limits, the successor's risk envelope, and the economic migration/ramp. Notice and opt-out are valuable, but do not turn a small trial into unlimited consent for an inattentive LP. Separate `M` as evidence threshold from actual AUM caps. [R:152–153,203][R]; [H:364–417][H]
4. **Make the three-sided trial offer financially credible.** Obtain a specific LP/deployer discovery budget, a curator's quoted cost and bond acceptance, and a believable AUM/fee opportunity on success. Determine whether anyone pays for reliable rejection when there are no promotions. Do not mistake assumed historical fees for future Canary-pool cash flow. [I:70][I]; [R:43–55,203][R]; [U][U]
5. **Specify a paid, fail-closed observation/execution service.** “No trusted executor” remains defensible; “no keeper needed” does not. State who submits actions/checkpoints, cost limits, permitted lateness, and what pauses when evidence is stale or too sparse. Preserve all-pool compatibility; do not automatically run an expensive full discovery process where no one can fund or observe it. [R:59–94,181–183][R]
6. **Validate the chosen policy, not a different diagnostic.** For a raw mandate, seek held-out net depositor benefit—or direct willingness to pay for selection/protection despite few winners. For a hedged mandate, include an executable hedge cost case. Reconcile full-twin lab winners with the actual triple-comparator policy. The selected product may legitimately fail to find a promotion; it cannot relabel hedged winners as raw success. [R:17,185–199][R]; [H:335–356][H]
7. **Narrow the pitch and research claims.** Lead with performance-gated authority plus independent exit; use signed bounds and receipts as support. Explain a no-winner outcome and a post-promotion risk case. A manager interview or funded pilot can strengthen impact more than a nominal ALM integration; any actual integration is optional and must be described honestly. [B:118–135,230–235][B]; [G:137][G]

#### Restrained core product

Recommended scope, subject to the owner's benchmark choice:
- **One declared LP mandate per pool/deployment**, one passive/configured incumbent, and a small explicitly budgeted candidate set. Depositors subscribe to this mandate, not an ambiguous promise of following a particular curator. All pool classes remain compatible in principle. [L:13–18][L]; [J:278–287][J]
- **Real, bounded canary trials**, earned-capacity rules, bounded signed actions, and comparable versioned receipts. It is probation with capital, not exact zero-capital candidate shadow mode. [I:17–24][I]
- **One consistent performance/fee objective.** If preserving the dynamic-skill lane, static bands are baseline settings, not promoted paid curators. A hedged-scored objective must state who supplies the hedge, or that none is supplied. [N:89–95][N]; [R:194–199][R]
- **Notice-based succession with continued risk limits and in-kind exit**, plus a clear no-winner/default outcome. Promotion is earned authority, not evidence that a strategy will remain profitable or safe at all future sizes. [H:247–261,364–417][H]; [J:102–106][J]
- **Explicit financing and liveness policy.** Measurement and strategy operations have a budget and a responsible economic actor, even if submission is permissionless. [R:59–94][R]

**Explicit non-goals for this core:** manufacturing active alpha; providing an internal hedge; a universal cross-pool/meta-vault allocator; retrospective hook attachment to arbitrary existing pools; token governance or manager auctions; credentialed LP access; lending/yield parking; streaming pay/clawback; a public reputation marketplace; proving sandwich immunity or gas savings; and making dynamic fees a prerequisite for curated discovery. Optional future fee capability at pool creation can be considered separately without turning a second product into the core. [B:51–135][B]; [J:193–215,247–255][J]; [README:19][README]; [U][U]

#### Minimum compelling user journey

1. **Deployer publishes a mandate:** pool, baseline, benchmark, candidate budget, fees, observation budget, successor limits, and notice/exit terms. The deployer has a concrete plan for capital and swap flow; broad compatibility alone is not the plan. [N:91–95][N]; [U][U]
2. **LP opts in once:** sees that the default remains passive/configured, how much can be spent discovering strategies, what “return” means, and what assets an in-kind exit returns. [L:13–35][L]; [H:235–260][H]
3. **Curator submits a versioned trial:** posts the agreed bond, declares immutable evaluation terms and intended risk, signs bounded actions, and understands the cost/duration and contingent AUM opportunity. [H:213–229,264–281][H]; [R:43–55][R]
4. **Both see a comparison, not only a rank:** raw investor outcome, relevant benchmark outcome, hedged diagnostic if used, costs, capacity earned, and why the strategy is or is not eligible. “No winner” is an honest result. [R:185–199][R]
5. **On success, LP gets a meaningful succession decision:** notice describes new authority and portfolio transition, not just a green promotion badge. Staying accepts the disclosed continuing limits; leaving needs no curator cooperation. [H:247–261,364–375][H]
6. **On failure or lack of evidence, default persists:** capacity cannot silently grow from an unobserved/unauditable record. The user can exit and the service reports why no upgrade occurred. This is a recommended lifecycle policy, not an assertion that every edge case is already implemented. [R:181–199][R]

#### Concrete interviews and evidence to collect

| Participant | Ask about actual behavior / obtain evidence | Decision this can settle |
|---|---|---|
| **Unhedged LPs with concentrated positions or existing ALM deposits** | Ask for the last delegation/range decision, realized manager fees and net outcomes, what caused them to exit, their desired token exposure, and willingness to allocate a specific discovery budget versus simply staying passive. Show a raw-loss/hedged-win example without hiding the divergence. | Whether this solves a paid problem; raw benchmark; exposure mandate; acceptable trial and successor risk. |
| **Professional LPs who hedge** | Obtain the actual hedge instruments, rebalance frequency, funding/basis/transaction costs, and ownership of operational responsibility. Ask whether a pool-local hedged record is useful enough to fund a pilot. | Whether the hedged-scored lane is a genuine first buyer rather than a mathematical fallback. |
| **Curators running real strategies** | Ask for quoted trial operating costs, existing net return series, normal tail losses, maximum acceptable bond/duration, required AUM after success, and competing ways they currently gain distribution. Present the static-twin exclusion and slashing terms explicitly. | Curator participation, fairness of benchmark/bond, promotion economics, and whether range selection should be paid. |
| **Pool deployers / treasury or liquidity sponsors** | Ask how they attract initial capital and swaps, who can commit a discovery/checkpoint budget, what managed-liquidity outcome they purchase, and whether they would choose a new Canary pool rather than existing liquidity. | Bootstrap feasibility, willingness to subsidize negative-result discovery, distribution, and broad-scope versus pilot priority. |

Stronger evidence than enthusiasm: a concrete mandate a participant would fund; a curator prepared to run under stated terms; real cost quotations; a willing liquidity sponsor; and held-out performance evaluated under the **same** promised benchmark and costs. No need to invent interview sample sizes or call a few conversations statistically representative.

#### Concept-stage go / no-go criteria

These gates concern the idea and customer offer, **not test counts, code size, security-audit completion, frontends, or testnet deployment**.

| Gate | Go / continue condition | No-go or retarget signal |
|---|---|---|
| **Customer/mandate** | A specific depositor population accepts the actual exposure, benchmark, discovery expense, and successor risk. | Users want raw improvement while the only benefit offered is unprovided hedging; no one values paid manager discovery versus the passive default. |
| **Benchmark coherence** | One rule consistently handles static configuration, capacity, pay, and displayed outcomes; immutable evaluation terms are intelligible to LPs and curators. | Static strategies are advertised as promoteable while their exact own-range twin makes them ineligible; a “plain” class still pays/allocates on hidden hedged skill. |
| **Economic evidence** | Either held-out, mandate-relevant net benefit at plausible scale, or credible willingness to pay for protection/rejection even when promotions are rare. | Hedged simulations and short annualised post-promotion returns are the entire evidence for unhedged depositor gains. |
| **Curator supply** | A real curator accepts the trial duration, bond, cost burden, fair evaluation, and credible future AUM opportunity. | Only example strategies participate, or the trial economics require indefinite unpaid work and uncompensated market-risk slashing. |
| **Discovery and successor risk** | Aggregate trial spend and post-promotion exposure are explicitly accepted by the capital provider. | The protection story ends at promotion or notice substitutes for any continuing limits. |
| **Pool bootstrap and liveness** | A deployer/sponsor can fund observation/execution and has a believable capital/flow path, with sparse/stale evidence handled honestly. | Imported historical fees fund the entire business case on paper, but no actor funds a new pool or submits required actions. |

If these gates fail for an unhedged managed-yield product, that does **not** require abandoning Canary immediately. Retarget to a genuinely hedged professional mandate, an explicitly paid manager-evaluation service, or a narrower accountability/consent primitive—but acknowledge the changed buyer and promise. Do not solve a demand failure by adding a dynamic-fee product and claiming it validates the original selection thesis.

#### Contrary arguments worth preserving

- **The absence of promotions is a feature of honest selection, not automatically product failure.** However, a paying buyer must value that information/protection; otherwise the simpler passive baseline dominates. [N:59–66][N]; [R:194–203][R]
- **Hedged skill can be exactly what professional LPs want.** Rejecting it merely because retail LPs are unhedged would be the wrong product choice if real hedge-capable customers appear. What remains unproven is the net executable payoff and their demand. [R:189–198][R]
- **Good static range selection may be useful expertise, not “luck.”** The own-range twin intentionally removes that source of value. Keeping it is defensible for dynamic attribution and manufactured-fee controls, but excluding paid range expertise is a choice—not economic truth. [N:89–95][N]; [J:60–63][J]
- **Slow trust can be an honest selling point.** Months of probation may be acceptable to long-horizon capital and curators with a funded route to meaningful AUM. It is not acceptable to assume all curators will finance it for reputational upside. [R:43–55,203][R]
- **All-pool compatibility avoids selecting only historically favorable regimes.** It should not force expensive statistical claims from a handful of observations. Adequacy and financing policies must be explicit and must not quietly overturn the owner's scope choice. [J:278–287][J]; [R:181–183,205–216][R]
- **A real ALM integration could help distribution or validation.** It is not automatically the best next step, especially where it alters graded capital into merely graded authority over a private pot. The current notes themselves make that distinction for Arrakis. [N:41–54][N]

### Gaps

- **Demand:** no interviews were conducted in this review, and the specified opened sources do not establish paying demand, committed pilots, curator participation, or liquidity sponsorship. This is a limitation of the reviewed evidence, not a claim that no relevant conversation exists anywhere.
- **Economic replication:** all replay outcomes are repo-reported. Strategies, fills, costs, benchmark construction, exclusions, and scale feedback were not independently reproduced. The notes explicitly identify autocorrelation-unadjusted daily t-statistics and several earlier data/marking corrections. [L:208–215][L]; [C:87–92][C]; [R:34,181,192][R]
- **Forward generalisation:** three reported regimes and a limited strategy family do not establish future alpha or prove no other strategy can win. Pool-level results are not universal across all pools/chains, and the thin-pool floor is not externally validated. [R:9–13,181–183,205–216][R]
- **Scale and distribution:** additional liquidity changes fee share, and historical replay cannot establish a new hooked pool's flow. The stable-pool evidence itself reports falling returns with larger position size. [N:88][N]; [J:11][J]; [U][U]
- **Curator business terms:** actual bond lock/return rights, insurance versus punishment semantics, trial cost quotations, contingent AUM commitments, and fee negotiation are unknown. The open-note and source definitions are not a complete commercial contract. [I:70][I]; [H:213–220,343–357][H]
- **External prior art:** this review did not reopen every external protocol named by old novelty notes. Those comparisons are useful repository-reported context, not freshly verified primary-source novelty findings. The narrowest safe claim is a distinctive combination requiring further validation, not “first ever.” [N:5–8][N]; [I:55–60][I]
- **Scope of this work:** no deployment, audit, test-count, dependency, or implementation-maturity judgments were made. The strongest recommended next work is resolving mandate/benchmark/funding decisions and obtaining customer evidence.

[B]: <file:///Users/mac/Downloads/UHI11%20Hookathon%20Theme%20Brainstorming%20(LMS%20Copy).txt>
[G]: <file:///Users/mac/Downloads/UHI11%20Hookathon%20Guidelines%20Slides%20(LMS%20Copy).txt>
[I]: <file:///Users/mac/Work/atrium-hack/UHI11_CANARY_IDEA.md>
[L]: <file:///Users/mac/Work/atrium-hack/research/CANARY_LEARNING_PATH.md>
[R]: <file:///Users/mac/Work/atrium-hack/research/CANARY_RESEARCH_ROUND2.md>
[J]: <file:///Users/mac/Work/atrium-hack/research/CANARY_JUDGE_REPLAY.md>
[N]: <file:///Users/mac/Work/atrium-hack/research/CANARY_NOVELTY_WRITEUP.md>
[C]: <file:///Users/mac/Work/atrium-hack/research/UHI11_GUIDE_COVERAGE_AND_NEXT_IDEAS.md>
[H]: <file:///Users/mac/Work/atrium-hack/canary/src/CanaryHook.sol>
[README]: <file:///Users/mac/Work/atrium-hack/canary/README.md>
[U]: https://docs.uniswap.org/contracts/v4/concepts/hooks
