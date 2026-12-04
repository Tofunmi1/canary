# Mechanism verification and preservation log

**Date:** 2026-11-19. **Classification:** independently performed standalone arithmetic, exact finite enumerations, read-only source inspection, and file fingerprints. These are not market replays, contract tests, deployment verification, customer research, or validation of a live statistical null.

## Execution

The new [`mechanism_verification.py`](mechanism_verification.py) uses only the Python standard library, prints to stdout, and performs no filesystem writes. Invocation from `/Users/mac/Work/atrium-hack`:

```sh
python3 -I -B 'research/research_notes/Canary mechanism and assembly improvements/mechanism_verification.py'
```

Initial and final scoped-verifier exit status: **0**. An intervening final-validation run exited **1** at the original whole-active-folder preservation assertion: shared verification outputs had changed after the initially matching snapshot. The verifier now retains and reports that baseline mismatch, while independently asserting the protected partials, Canary source tree, prior concept-notes tree and selected source/report files. A successful scoped exit does **not** mean the whole shared folder is unchanged.

No Forge command, historical replay script, package installation, source edit, commit, or deployment was performed by this workstream. In particular, the protected `mathematical_checks.py` was **not imported or executed**; its `main()` would overwrite `mathematical_checks.json`. Its contents were read, and the partial JSON was read to compare separately recomputed results.

## Independently recomputed results

All dollar examples below assume the indicated reference-notional convention; none forecasts investment returns.

| Check | Observed result | Interpretation / limitation |
|---|---|---|
| Two epochs, scores +0.5%, −0.5%; seed 1% of $1M; executed fractions 0.1, 1; κ=200 | Uncoupled exposures $1,000/$20,000 give **−$95**; coupled exposures $1,000/$11,000 give **−$50** | Coupling repairs this fixed-notional scored-P&L example. |
| Single −10% score with $10,000 exposure and lower score clip at −0.5% | Scored P&L **−$1,000**; overshoot **$950**; wealth ends at zero | The −$50 base floor plus $950 overshoot accounts for the loss; clipping does not refund it. |
| Positive evidence cap M=2, scores +2%, +0.5% | P&L **+$300**, final wealth 2, discarded evidence surplus 5 | Gains continue after the evidence cap; capped wealth alone is not a cumulative fee base. |
| Same coupled two-epoch example, reference notional $1M then $2M | P&L **−$105**; fixed-notional formula incorrectly gives −$50; variable-coefficient identity gives **−$105** | Cash-flow/NAV scaling needs its own summation-by-parts terms. |
| Scores +2%, +0.5%, reference notional $1M then $2M, evidence cap M=2 | P&L **+$400**; variable-coefficient identity **+$400**; fixed-notional expression **+$300** | Each positive cap surplus retains its own epoch's dollar coefficient; changing notional does not permit dropping that term. |
| Three-epoch exact paths, λ in {1/4, 1/2, 1}, M in {2, 50}, scores in {−2%, −0.5%, +0.5%}, executed fractions in {0, 0.1, 1} | **4,374 cases**, no rational identity or corresponding overshoot-adjusted floor failures | A finite check supports the algebra under those assumptions, not all investor-NAV claims. |
| κ=λ/b, b=0.5%; uncoupled linear factor killing boundary | λ=1/4: **2%**; λ=1/2: **1%**; λ=1: **0.5%** | Boundary is b/λ, not b in general; a coupled positive c rescales it further. |
| Lower-bounded values {−b, +3b}, then mean removal | Centered values {−2b, +2b}; expected floored factor **3/2**; reclip gives mean **b/2** | Neither clip-then-center nor an unpriced reclip establishes a raw-mean-zero betting null. |
| Two initially iid fair ±b observations, two-sided whole-path centering; skip first bet; bet at time 2 iff first centered observation is negative | Expected final wealth **5/4** | A look-ahead-centering counterexample, not the exact positive-only sample-mean subtraction or betting strategy used by `floorcheck.py`. The inspected script subtracts a positive whole-path mean and then reclips in `run()`; neither establishes live conditional-null assumptions. |
| Analytical raw-mean-zero distribution: +0.05% with probability 0.999, −49.95% with probability 0.001 | Clipped mean **0.0004945**; expected factor **1.0989**; 42 gains reach M=50; prefix probability **0.9588496310845509** | The clipped-score null is false despite raw mean zero. The tail distribution is illustrative, not a measured market probability. |
| Genuinely conditional-mean-zero iid ±b null, predictable c=1/2 when previous W>1, otherwise 1; M=4; eight epochs | **256 paths**, crossing probability **3/16**, below **1/4**; each epoch's mean W≤1 | A correctly specified finite example, not empirical proof of Canary's live null. |
| Two controls with checkpoint returns (1%,0) and (0,1%); candidate (0.75%,0.75%) | Max after sums: **+0.5%**; sum after checkpoint maxima: **−0.5%** | Hook interval aggregation and Round 4 judge aggregation need separate policy labels. |
| A=$1.1M, S=1M, passive price=1.05, relative HWM=1, fee rate 20% | Fee **$10,000**; fee shares **1,000,000/109**; post-fee share price **1.09**; relative HWM **109/105** | Dilutive shares have exactly $10,000 post-mint value in this homogeneous, no-flow example. |
| Winning sleeve +$100k, losing sleeve −$120k, common costs $5k; 20% fee | Winning-sleeve fee would be **$20,000**; aggregate relative surplus **−$25,000**; permitted aggregate performance fee **$0** | Sleeve positive parts are not aggregate earned surplus. |
| Vault $800k versus passive $750k, both starting at $1M | Relative-only fee **$10,000**; additional absolute-recovery hurdle would allow **$0** | Losing less is positive relative value, not absolute capital recovery. |
| $4,000 trial, optimistic eligible edge 4%/year, 20% take | **$32/year** before expenses | The 4% assumption is hypothetical eligible excess; Round 4's configuration residual is not proven eligible v1 fee income. |
| 180 days, 20 checkpoints/day, old modeled cost $5.92 each | **$21,312** | Illustrative recurring funding requirement, not a current keeper quote. |
| Five tests, total family error 1% | Equal per-attempt threshold **500**; a 1% seed mechanically multiplied by 500 would imply **5× NAV** | Statistical thresholds and capital ceilings cannot be the same budget. |
| Fixed-flow dilution toy, competing liquidity 19× trial liquidity | Per-capital fee yield relative to trial at scales 1/5/20/100: **1, 5/6, 20/39, 20/119** | Conditional arithmetic only; flow, routing, prices and competitors can respond. |

The verifier matched **19 named comparisons** with the protected partial JSON, including both allocation P&Ls, the overshoot and cap examples, changed-notional P&L, centering and clipped-null examples, valid-null enumeration, comparator order, fee shares/HWM, aggregate fee cap, relative-only loss fees, trial finance, multiplicity, and four dilution scales. This is reuse with independent arithmetic, not blanket endorsement of every label in the partial artifacts.

## Inspected local economic/statistical passages

- `research/CANARY_RESEARCH_ROUND2.md:220–272`: latest comparator results, clipping/coupling repairs, power limitations and unresolved funding.
- `research/lab/real/pools/judge.py:346–397`: endpoint returns, frozen opening portfolio and checkpoint-wise comparator maximum.
- `research/lab/real/pools/fwer.py:20–23,38–47`: lower clipping precedes empirical mean removal; null factors are then floored.
- `research/lab/real/pools/floorcheck.py:12–18,37–44`: coupled accounting and whole-path centering in its reported null experiment. The script was not run.
- `canary/src/CanaryHook.sol:335–361,402–478`: interval comparator maximum, per-sleeve scored gain/fees, separate capacity, virtual twins and endpoint accumulators.
- `canary/src/CanaryMath.sol:31–36,73–93`: post-arbitrage reference valuation, uncoupled linear betting step and wealth-based capital convention.
- Prior concept report and its economics, guarantees, architecture and product notes: background, not newly accepted user decisions.
- Existing assembly/Solar, Foundry and meter notes: engineering boundaries and I2/I4 interfaces; their experiments were not rerun.

## Primary-source inspection

Focused families below establish stated reasoning or documented mechanics, not deployed Canary behavior. All accessed **2026-11-19**. A commit date is the reviewed revision's date, not the date each function was introduced.

| Family | Reviewed version and direct source | Relevant passages |
|---|---|---|
| LVR | [2208.06046v6](https://arxiv.org/html/2208.06046v6), [version history](https://arxiv.org/abs/2208.06046v6): v6 posted 2026-08-20; manuscript current-version date 2026-05-03 | Theorem 1/Eq.13, §5.2, §§7.1/7.4: exposure versus residual, conceptual not mandatory hedging, frictionless attribution versus actual costs. |
| Anytime-valid inference | [2210.01948v2](https://arxiv.org/html/2210.01948v2), [history](https://arxiv.org/abs/2210.01948v2): 2023-06-17 | §§2.2–2.5, §5.3/Eq.24, §6.4: conditional factors, Ville, predictable bets, e-hacking. |
| Uniswap v4 core | [revision bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6](https://api.github.com/repos/Uniswap/v4-core/commits/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6), 2026-10-23 | [Position.sol:76–101](https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Position.sol#L76-L101), [StateLibrary.sol:147–155](https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/StateLibrary.sol#L147-L155), [Pool.sol:384–405](https://github.com/Uniswap/v4-core/blob/bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6/src/libraries/Pool.sol#L384-L405): funded position fees, donation warning, active-liquidity denominator. |
| ERC-4626 | [revision cf8bff877b00d56cec0c60007a25bae0937d0d03](https://github.com/ethereum/ERCs/blob/cf8bff877b00d56cec0c60007a25bae0937d0d03/ERCS/erc-4626.md), 2024-09-25; standard created 2021-12-22, Final | Abstract, definitions, conversion/preview methods and rationale: single asset, asset/share fee distinction, allocation/accounting not prescribed. |
| Derive fees | [official fee documentation](https://docs.derive.xyz/vaults/fees.md), undated/unversioned, inspected on access date | Dilutive mints; fee settlement before flows; benchmark-denominated post-fee HWM; alignment stake, not reimbursement insurance. No implementation/deployment verification. |
| Morpho V2 | [revision 2492b8d386257558ae7c4a7f47b7665a86474542](https://api.github.com/repos/morpho-org/vault-v2/commits/2492b8d386257558ae7c4a7f47b7665a86474542), 2026-11-18 | [VaultV2.sol:138–149,534–558,562–574](https://github.com/morpho-org/vault-v2/blob/2492b8d386257558ae7c4a7f47b7665a86474542/src/VaultV2.sol#L534-L574): role/cap separation, allocation-time absolute/relative checks, authorized reduction. |

## Byte preservation

A read-only baseline was captured **before creating any new workstream file**. Tree digests sort regular file paths and hash `relative_path + NUL + SHA256(contents) + newline`; they do not assert timestamps, permissions or deployment provenance. Only the three new root-relative paths are excluded from the active notes tree fingerprint. The initial successful arithmetic run matched these baselines; they are retained unchanged below, not replaced by the later shared-folder snapshot:

| Initial scope | Initial regular files | Baseline SHA-256 path/content digest |
|---|---:|---|
| Active notes folder and its existing experiment subdirectories | 1,706 | `79bc8ba3e91a7474ac2df4662b7b6531623cb6d034439950b649cb806d4991ad` |
| `canary/src/` | 12 | `51d0c3463037a4e726d4cc3ff3da81b348cbbab573ff2fea2368fa266d311c10` |
| Prior concept-validation notes folder | 4 | `5642e9af6f801c2dcfeef67b8d498fe581480ea8fed5062208975079098355ba` |

The final observed scoped-verifier snapshot was:

| Scope | Observed files | Observed digest / baseline status |
|---|---:|---|
| Shared active notes tree, excluding only this workstream's three files | 1,951 | `0212d66bdcd914dcff2ad3d2bab6d9bc88344de1225fc083b671543584919ff2` — **does not match** initial baseline |
| `canary/src/` | 12 | **Matches** initial baseline |
| Prior concept-validation notes | 4 | **Matches** initial baseline |

During investigation the shared tree had already grown to 1,946 files; recent changes included `verification_experiments/commands.jsonl`, deployment logs and `verification_experiments/actual-hook-deploy/` build/cache outputs. This workstream neither edited nor ran those artifacts. The observed activity is consistent with other work continuing in the shared folder; its precise origin was not independently established. No per-file baseline for the entire initial tree was retained, so preservation of **every** original active-folder file cannot now be certified from the aggregate digest. Do not delete, roll back or attribute those changes to this workstream. The separately fingerprinted scopes and selected files below still match.

Selected baseline fingerprints:

```text
mathematical_checks.py   9ca77e47ece09cb44af15244abd6f63790eb1ca888ca23e8c58752154fa03edf
mathematical_checks.json 8038ad0e060447b762228e112920406d5e4f3b3b16931f1ac261d4c135cca76a
research/CANARY_RESEARCH_ROUND2.md b4144606e1cbf00f3866d59396aefea4f3b11f84adb30ebb5bb3e99b023a5c61
UHI11_CANARY_IDEA.md 5174c49d0426dfeaf32642992e96a2d7d5d245035bb93967054608a046707416
research/reports/Canary concept validation and improvements.md a0683614d8023a42bcb90d9e2fb9769f9994df308f8fb0dfe47a86bb3acfc90b
```

The repository already contained staged dependency entries and extensive untracked user work. `git status --short` was inspected; no reset, checkout, deletion, staging or commit was used. This workstream creates/edits only `mechanism_improvements.md`, `mechanism_verification.py` and this log in the permitted active folder. It edited no pre-existing file. Protected partials, source files and prior notes match the recorded fingerprints; the broader shared-tree limitation remains explicit.

## Final handoff validation

- **Length:** 3,820 tokenized body words including formulas/source register, with Markdown link-definition lines excluded; 3,407 whitespace-delimited body tokens. Even including link definitions, the tokenized count is 3,965. All are within the requested 2,500–4,000 range. Count regex: `\b[\w]+(?:[’'-][\w]+)*\b`.
- **Links:** all 11 local reference targets resolve to existing files; all 19 reference definitions cover the used reference links, with no undefined references.
- **Sources:** the three GitHub revision APIs returned the pinned SHAs and listed dates; LVR v6/SAVI v2 histories returned the recorded version dates. Pinned Position, StateLibrary, Pool and Morpho passages returned HTTP 200 and supported the cited mechanics; Derive's official fees page again confirmed dilution/HWM/settle-before-flows. These are read-only source checks, not deployment verification.
- **Mathematics:** final verifier completed 4,374 fixed-notional cases, 256 valid-null paths, 19 partial comparisons and the added changing-notional/positive-cap case. Exact own-range replication is correctly described as nonpositive under full-max, not always zero. The −21.9% reported APR is raw excess versus full-range, not an asserted absolute return. The 1.25 centering toy is explicitly distinguished from `floorcheck.py`'s exact positive-only centering law.
- **Limits/preservation:** no historical market, contract, hedge, customer or funding experiment was run. Final protected-scope checks pass; shared active-folder drift remains reported rather than hidden behind a new baseline.
