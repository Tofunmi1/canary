# Canary integration and profile verification

Verified **19 November 2026**. This is the final, narrowly scoped evidence-reconciliation pass, not another research round, a source fix, a production audit, or an exploit investigation.

## Outcomes

| Workstream | Result | Important limit |
| --- | --- | --- |
| **A — Full-Hook compiler/profile reconciliation** | Fresh unchanged deploy runtimes are **24,560 / 24,558 bytes** under solc 0.8.26 / 0.8.38; both ordinary local creations succeed with explicit EIP-170 enforcement. Default runtimes are **32,813 / 32,811 bytes** and both creations fail. | Deploy margins are only **16 / 18 bytes**, not feature headroom or production-readiness evidence. Flag-address mining and flagged-pool deployment integration remain unverified. |
| **B — Successful signed self-swaps (F1)** | Both directions complete after a real liquidity modification but omit the meter record, passage-clock observation, and `lastSwapBlock` update. Both ordinary-router controls record exactly once. | Passing **characterization** tests confirm the unchanged gap; they do not repair it or demonstrate vault loss. |
| **C — Feasible capacity/public-bounds runtime checks (F2/F3)** | A real equal-endpoint liquidity island makes the enabled capacity shortcut approximately **33.3331% too large**. Actual summaries-enabled readouts reproduce a nonexistent-bucket alias, nonzero empty-range growth, bounded-call OutOfGas, and `Panic(0x11)`. | These executions use enabled `CanaryMeterHook` modes. The normal CanaryHook fixture's lean module has capacity and summaries disabled. Broader cases and a real production-limit dense walk remain gates. |

**Six distinct new tests pass under each profile**, with matching nongas outputs and retained optimized `--decode-internal` traces. This is **not** a rerun of the README's original 145-test suite. Repeated profile/trace runs are not additional distinct correctness tests. All **1,363 baseline-recorded files** remain byte-identical in the explicitly snapshotted protected scope.

Canonical reconciled evidence: [full-Hook artifacts](verification_experiments/full_hook_artifacts.json), [corrected integration qualification](verification_experiments/actual_integration_artifacts_corrected.json), [corrected compiler-input fingerprints](verification_experiments/integration_source_fingerprints_corrected.json), [runtime/trace/gas analysis](verification_experiments/runtime_trace_and_gas_analysis.json), and [preservation result](verification_experiments/preservation_result.json).

## A. Full Hook: profile, compiler, size, and ordinary creation

### Fresh full-project builds

Both full builds read unchanged `canary/src`, dependencies, and original tests, excluding only `ForkRealPool.t.sol`; both retain the **79-source solc 0.8.26** and **73-source solc 0.8.38** compiler groups. Compiler code generation succeeds under both profiles. The default `forge build --sizes` exits **1** because the resulting runtime exceeds EIP-170, not because Solidity compilation failed; deploy exits **0**.

All four entries below are the **full `CanaryHook`**, not meter wrappers or microbenchmarks. Creation lengths exclude constructor arguments. Runtime lengths include the emitted metadata; immutable substitution changes contents, not lengths. EIP-170 margin is `24,576 − runtime bytes`.

| Profile | Compiler identity | Optimizer runs | Creation bytes | Runtime bytes | EIP-170 margin |
| --- | --- | ---: | ---: | ---: | ---: |
| default | 0.8.26+commit.8a97fa7a | 44,444,444 | 34,229 | 32,813 | -8,237 |
| default | 0.8.38+commit.1835d247 | 44,444,444 | 34,227 | 32,811 | -8,235 |
| deploy | 0.8.26+commit.8a97fa7a | 200 | 25,976 | 24,560 | 16 |
| deploy | 0.8.38+commit.1835d247 | 200 | 25,974 | 24,558 | 18 |

Shared settings are **Cancun, viaIR, optimizer enabled, bytecode hash `none`**. [Tool/compiler provenance](verification_experiments/tools_and_compilers.json) retains installed binary SHA-256 values, version outputs, and selected nonsecret effective profile settings. Forge, Cast, and Anvil are **1.5.1-stable**, commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`; no installation was performed.

The fresh default Hook's compiler identity, code-generation settings, source keccaks, and creation/runtime bytes match the original compiler-qualified artifacts. Thus [the prior empirical note's default 32,813-byte result](foundry_traces_and_benchmarks.md#L46) remains correct. [README line 19](../../../canary/README.md#L19) explicitly claims **24,560 bytes / 16-byte margin under deploy**, but does not identify its historical compiler. That claim reproduces with the **installed 0.8.26 path**; this does not retrospectively pin the compiler used to write the README. The installed 0.8.38 full Hook is two bytes smaller.

Exact fresh artifacts: [default 0.8.26](verification_experiments/full-default-out/CanaryHook.sol/CanaryHook.0.8.26.json), [default 0.8.38](verification_experiments/full-default-out/CanaryHook.sol/CanaryHook.0.8.38.json), [deploy 0.8.26](verification_experiments/full-deploy-out/CanaryHook.sol/CanaryHook.0.8.26.json), and [deploy 0.8.38](verification_experiments/full-deploy-out/CanaryHook.sol/CanaryHook.0.8.38.json). Their creation/runtime template hashes, source fingerprints, settings, and immutable-reference sites are retained in the artifact report; live post-constructor code hashes are separately recorded below.

### Ordinary local CREATE, with size enforcement

The corrected experiment owns an ephemeral **loopback-only** Anvil with `--hardfork cancun --code-size-limit 24576 --gas-limit 30000000`, chain ID 31337, and **12,000,000 gas per creation transaction**. It performs ordinary unlocked-account CREATE, without `to`, using the actual fresh artifacts and explicit constructor arguments. PoolManager, MockOracle, and the lean CanaryMeter are created first; four Hook attempts complete the **seven-creation** experiment.

| Profile / compiler | Receipt status | Deployed bytes | Receipt gas |
| --- | ---: | ---: | ---: |
| deploy / 0.8.26 | 1 | 24,560 | 5,385,177 |
| deploy / 0.8.38 | 1 | 24,558 | 5,384,781 |
| default / 0.8.26 | 0 | 0 | 12,000,000 |
| default / 0.8.38 | 0 | 0 | 12,000,000 |

Both defaults fail and leave no code at their expected CREATE addresses under the explicit size limit, consistent with the oversized full runtimes. Both deploy variants finish their constructors and produce the expected runtime lengths. This establishes **ordinary constructor-creation feasibility for the tested unchanged deploy artifacts**, not a usable flagged Hook deployment. No CREATE2 flag mining, flagged-pool initialization, remote RPC, or remote deployment was attempted. The retained Anvil trace responses have **empty `structLogs`**: receipts/status/code checks are evidence, but there is no opcode-level trace proving the precise creation-failure step.

[Creation result](verification_experiments/ordinary-local-creation-corrected/result.json) contains exact Anvil argv, constructor words, artifact hashes, receipts, expected addresses, runtime lengths/hashes, and trace-response fields. [RPC records](verification_experiments/ordinary-local-creation-corrected/rpc.jsonl) and individual receipt/trace files are retained alongside it. Both owned Anvil attempts were terminated by their script with exit **0**: [initial shutdown](verification_experiments/ordinary-local-creation/owned_node_shutdown.json), [corrected shutdown](verification_experiments/ordinary-local-creation-corrected/owned_node_shutdown.json).

**A 16/18-byte margin cannot be budgeted as room for F1 fixes or new mechanisms.** Any implementation change needs a fresh full-Hook size check and likely module/carve-out work before claiming deployment feasibility.

## B. F1: successful signed intents versus ordinary router swaps

### Actual-code fixture and after-modification baseline

[IntentCoverage.t.sol](verification_experiments/integration_tests/IntentCoverage.t.sol) inherits the **unchanged `CanaryHookBase`** setup, constructor arguments, signed-intent machinery, pool helpers, and unlock/settlement scaffolding. The Hook, PoolManager, MockOracle, pool helpers, and tokens are compiled with **0.8.26**; the actual **0.8.38 CanaryMeter** is supplied as a byte-identical corresponding-profile artifact. The original setup's hardcoded `out/CanaryMeter.sol/CanaryMeter.json` is satisfied inside each private root, never by replacing `canary/out`.

Each signed test starts from an identical snapshot and runs the same signed **+100e18** liquidity modification with the swap **off** to measure the exact after-modification baseline. It restores that snapshot before running the swap-on intent. The swap-start liquidity is therefore **1600e18**, not the pre-modification **1500e18**. Price/tick and both global-growth fields are checked unchanged by the swap-off modification. The measured actions use valid signatures, input **1e18**, LP fee **3000**, and one completed real core swap in each direction.

For input-side global Q128 growth `G`, expected recorded growth is `((G_after − G_afterMods) mod 2^256) >> 32`, then masked modulo `2^128`. The full-grid meter increment uses independent lane subtraction modulo `2^128`; raw token fees are not being equated to Q96 growth.

| Action | Tick path | Swap-start L | Expected encoded growth Q96 | Actual full-grid increment | Module records |
| --- | --- | --- | ---: | ---: | ---: |
| Signed intent / token0 | 29 → 17 | 1600e18 | 148552804714245632987894 | 0 | 0 |
| Signed intent / token1 | 29 → 42 | 1600e18 | 148552804714245632987894 | 0 | 0 |
| Router / token0 | 29 → 16 | 1500e18 | 158456325028528675187087 | 158456325028528675187087 | 1 |
| Router / token1 | 29 → 43 | 1500e18 | 158456325028528675187087 | 158456325028528675187087 | 1 |

Both signed actions run at block **103**, but leave **`lastSwapBlock = 102`**, **clock pending block 102**, and **clock pending tick 29**. The **entire clock is unchanged**, and recorded module storage writes are **0**. Router controls instead update the block marker and pending clock to the action's block/end tick, and assert exactly **one** correctly parameterized meter call. Seed router swaps happen earlier and are **excluded** from these action-only counts.

Success is established by positive swap-output deltas, directional price movement, one modification followed by one swap, a completed Hook `Receipt`, changes to both Hook token inventories relative to the after-modification control, and the original unlock returning successfully to its locked state. PoolManager's unlock requires all outstanding deltas to be settled before returning; post-transaction transient reads alone are not the settlement proof. **Signed swap output is netted with liquidity-modification deltas**: this is not a claim that PoolManager made a separate output-token transfer to the Hook.

This upgrades [the original F1 source finding](assembly_and_solar_review.md#L215) to a successful actual-code runtime characterization under both profiles. Supplied v4 [beforeSwap](../../../canary/lib/v4-core/src/libraries/Hooks.sol#L248) and [afterSwap](../../../canary/lib/v4-core/src/libraries/Hooks.sol#L285) bypass the hook's own manager operation; [CanaryHook._doIntent](../../../canary/src/CanaryHook.sol#L500) does not explicitly meter its self-swap. No source fix, downstream exploitation, or deposit-loss demonstration is claimed.

### Matched profile gas, correctly scoped

These are **immediately measured isolated outer-call totals**, intrinsic-inclusive and **already refund-settled**, using [the previously calibrated five-word `lastCallGas()` ABI](foundry_traces_and_benchmarks.md#L61). The second word is the total; the fourth is the applied refund. Do **not** subtract the refund again. These actions were **not replayed on Anvil**. Aggregate `[PASS]` test gas includes setup/control branches and is not the action measurement.

| Action | Default total gas | Deploy total gas | Deploy − default | Applied refund, both profiles |
| --- | ---: | ---: | ---: | ---: |
| Router / token0 | 186,828 | 191,212 | 4,384 | 0 |
| Router / token1 | 170,582 | 174,942 | 4,360 | 0 |
| Signed intent / token0 | 919,319 | 932,930 | 13,611 | 19,900 |
| Signed intent / token1 | 902,203 | 915,761 | 13,558 | 19,900 |

Gas is profile-matched for the **0.8.26 Hook plus corresponding-profile 0.8.38 meter/dependencies**, not an integrated 0.8.38 Hook benchmark. Router and signed-intent actions perform different work; their subtraction does **not** isolate the cost of the missing record or price an unimplemented fix. Prior default microbenchmark values are not deploy-profile full-Hook gas claims.

Action-only external frames in the retained logs:

| Action | Default trace lines | Deploy trace lines |
| --- | --- | --- |
| Router / token0 | 2143–2299 | 2141–2297 |
| Router / token1 | 2795–2949 | 2793–2947 |
| Signed intent / token0 | 3697–3927 | 3695–3925 |
| Signed intent / token1 | 4713–4939 | 4711–4937 |

The [default trace](verification_experiments/logs/actual_integration_default_decoded_complete.log) and [deploy trace](verification_experiments/logs/actual_integration_deploy_decoded_complete.log) retain external calldata, events, returns, settlement, and the immediate gas return. [Runtime analysis](verification_experiments/runtime_trace_and_gas_analysis.json) stores their SHA-256 values, exact action boundaries, extracted external evidence with line numbers, and counts.

## C. F2/F3: real capacity island and bounded public-read failures

### F2 — Same real endpoints, different interior liquidity

[CapacityAndBounds.t.sol](verification_experiments/integration_tests/CapacityAndBounds.t.sol#L55) creates a **real PoolManager pool** with tick spacing **60**, actual summaries/capacity-enabled `CanaryMeterHook` bucket width **600**, and **64 buckets**. Background liquidity is **100e18** on `[-600,600)`. An island `[60,180)` adds another **100e18**, producing authentic initialized-tick nets **+100e18 / -100e18** strictly inside the same `[0,600)` bucket. A successful token1 exact-input **partial fill** moves price/tick **0 → 240** and consumes **1816198128042490408** token1 units including fee; both endpoint liquidities are **100e18** despite the two interior crossings.

A second **unchanged actual CanaryMeter**, width **20** with **512 buckets**, records the authentic start snapshot over the **same pool**, with `vm.prank` only to satisfy the module's authorized-hook check. Its start/end buckets differ, forcing the actual walk without fabricating snapshot, global-growth, or liquidity values. Both meters conserve the measured input-side encoded total **2877885125312923084567148 Q96**; the discrepancy is liquidity-normalized capacity, not missing whole-grid growth.

| Capacity measurement | Q160 value |
| --- | ---: |
| Current equal-endpoint shortcut | 530876103801830342218720 |
| Forced actual narrow-grid walk | 398157675025032268702554 |
| Native initialized-region reference | 398157675025032293928615 |
| Independent geometric-region reference | 398157675025032268702559 |

The native reference snapshots actual `getFeeGrowthInside` **after both modifications** for the continuously initialized regions `[-600,60)`, `[60,180)`, and `[180,600)`. Their actual Q128 deltas partition the input-side global delta; each region's capacity is `floor(deltaQ128 × 2^32 / L_region)`. The geometric reference independently uses token1 sqrt-price differences and the authentic region liquidities, then the recorder's documented normalization.

Forced walk versus geometric reference differs by **5 Q160 units**. Forced walk versus native reference differs by **25,226,061**, within the case-specific bound **1,753,802,028**. The fixture derives that bound as `floor(12 × 2^160 / L_min^2) + 64` for **three liquid core steps, fixed 3000-ppm LP fee, and zero protocol fee**. It is not a general fee/capacity oracle. Shortcut excess over the native reference is **333331333543812763 WAD**, approximately **33.3331%**, far beyond this rounding allowance.

This is a real runtime witness for [F2's invalid endpoint inference](assembly_and_solar_review.md#L225), not the earlier illustrative equal-weight example. Default external evidence includes the real Swap at line **1450**, authentic shadow `record` at **1567**, and capacity calls/returns at **1593–1596**. Both profiles assert the same results. It does **not** show the normal capacity-disabled CanaryHook using this erroneous value, nor establish reverse-direction, zero-liquidity-endpoint, general rounding, or dense-walk behavior.

### F3 — Actual summaries-enabled public readouts

The second capacity fixture test executes actual `CanaryMeterHook` readouts after that real swap, not a rewritten storage-read wrapper:

| Call on the 64-bucket wide meter | Observed result under both profiles |
| --- | --- |
| `growthInBuckets(pid, 64, 64)` | Nonexistent bucket 64 aliases the populated first block summary: **2877885125312923084567148 Q96**. |
| `growthInTicks(pid, 120, 120)` | Empty tick interval returns that same nonzero whole-bucket growth. |
| `growthInBuckets(pid, 0, 63)`, gas budget 100,000 | Succeeds with 64-byte returndata. |
| `growthInBuckets(pid, 0, uint256.max)`, gas budget 100,000 | Fails with **OutOfGas** and empty returndata. |
| `growthInTicks(pid, 0, int24.min)` | Fails with exact ABI-encoded **`Panic(0x11)`** at upper tick **-8388608**. |

Default external read/failure evidence is at **856–873**; deploy is at **854–871**. Passing source assertions check the alias/nonzero values, valid and invalid calls under the **same bounded budget**, returndata lengths, and exact panic bytes. The bounded OOG witness does not require waiting for a uint256-sized loop to complete or establishing its eventual wrap behavior.

These executions corroborate [F3's public API integrity/gas-boundedness finding](assembly_and_solar_review.md#L235). They are invalid-input **view** behaviors, not arbitrary storage writes, confidentiality breaches, or an established vault-loss exploit. Canary's ordinary range-twin path uses aligned/bounded conversion. Unexecuted Fenwick/internal-write extremes are not promoted to runtime findings here.

## Provenance, trace interpretation, and preservation

- Private [default config](verification_experiments/actual-hook-default/foundry.toml) and [deploy config](verification_experiments/actual-hook-deploy/foundry.toml) remap directly to unchanged original source/test/dependency files, pin installed solc 0.8.26, and isolate their `out`/`cache`. Corresponding-profile full-build **0.8.38** CanaryMeter and CanaryMeterHook artifacts are copied to each private `out` for actual-code deployment helpers. **All four copies remain whole-file byte-identical after testing.**
- [Corrected qualification](verification_experiments/actual_integration_artifacts_corrected.json) verifies full-versus-integration compiler identity, creation/runtime bytes/hashes, semantic codegen settings, source keccaks, normalized targets, and immutable offsets for **CanaryHook, PoolManager, MockOracle, PoolSwapTest, PoolModifyLiquidityTest, and MockERC20**, under each profile. Only absolute Canary source prefixes are normalized for comparison; original metadata is retained.
- [Corrected fingerprints](verification_experiments/integration_source_fingerprints_corrected.json) qualify **7 retained build-info files / 543 compiler-input entries**: **538 original-baseline entries and 5 new-fixture entries**, not 543 unique files. All compiler inputs match current files and the baseline where applicable. Build-info SHA-256 values, exact settings, compiler fields, configs, and individual input SHA-256 values are retained.
- Foundry's `solcLongVersion` contains **only semver** here. Commit-qualified compiler identity is checked against **compiler-emitted output metadata**, not assumed from that field. The initial unsuffixed qualification reports are retained false failures of the old matching check; the **`_corrected.json` reports and corrected log are canonical**. They show no source/bytecode disagreement.
- Both optimized profiles retain feasible `-vvvv --decode-internal` traces. **Optimized internal argument decoding is not authoritative**: default line **2142** displays `_swap(true, 1)`, while external calldata at **2143/2170** and the successful event use input **1e18**. Other internal frames also visibly misdecode. Conclusions use **passing source assertions and external calldata/events/returns**, not those decoded internal arguments or debug-profile gas.
- [Before snapshot](verification_experiments/original_hashes_before.json), [after snapshot](verification_experiments/original_hashes_after.json), and [preservation result](verification_experiments/preservation_result.json) show **1,363 / 1,363 unchanged**, with no added/removed/changed files **in the protected snapshot scope**: Canary `src`, `test`, `lib` (excluding `.git` internals), normal `out`, `cache`, `vectors`, selected config/README files, the three supplied completed notes, and the two snapshotted research proposals. Existing broader research/experiment material was not rewritten. All work added by this pass is confined to `verification_experiments/` and this new note; no commits, resets, removals, dependency installs, or source/config rewrites were performed.

## Exact command and evidence register

[commands.jsonl](verification_experiments/commands.jsonl) records exact argv, working directory, explicit profile overrides, timeout/elapsed time, exit code, and raw-log path for every logged execution. Logs include the same `RUN_RESULT`. Reports/logs are one-shot outputs: **use fresh paths and logger labels for any rerun; do not overwrite these retained roots/reports**.

The executed command families below use `CANARY=/Users/mac/Work/atrium-hack/canary` and `VERIFY=/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/verification_experiments`; their fully expanded commands are in the register and raw logs. Shown for audit, not to rerun into retained outputs:

```sh
FOUNDRY_PROFILE=default forge build --root "$CANARY" --out "$VERIFY/full-default-out" --cache-path "$VERIFY/full-default-cache" --offline --no-cache --build-info --sizes --skip ForkRealPool.t.sol --color never
FOUNDRY_PROFILE=deploy forge build --root "$CANARY" --out "$VERIFY/full-deploy-out" --cache-path "$VERIFY/full-deploy-cache" --offline --no-cache --build-info --sizes --skip ForkRealPool.t.sol --color never
FOUNDRY_PROFILE=default forge test --root "$VERIFY/actual-hook-default" --config-path "$VERIFY/actual-hook-default/foundry.toml" --offline --isolate --match-contract '^(IntentCoverageVerification|CapacityAndBoundsVerification)$' --build-info -vvvv --decode-internal --color never
FOUNDRY_PROFILE=deploy forge test --root "$VERIFY/actual-hook-deploy" --config-path "$VERIFY/actual-hook-deploy/foundry.toml" --offline --isolate --match-contract '^(IntentCoverageVerification|CapacityAndBoundsVerification)$' --build-info -vvvv --decode-internal --color never
```

| Canonical execution | Raw log | Exit |
| --- | --- | ---: |
| Full default build / sizes | [log](verification_experiments/logs/full_hook_default_profile_build.log) | 1 (expected EIP-170 size rejection) |
| Full deploy build / sizes | [log](verification_experiments/logs/full_hook_deploy_profile_build.log) | 0 |
| Full artifact reconciliation | [log](verification_experiments/logs/inspect_full_hook_profiles.log) | 0 |
| Profile-matched private meter preparation | [log](verification_experiments/logs/prepare_profile_matched_private_meter_artifacts.log) | 0 |
| Ordinary local creation, corrected | [log](verification_experiments/logs/ordinary_full_hook_local_creation_corrected.log) | 0 |
| Six actual-code tests, default, decoded | [log](verification_experiments/logs/actual_integration_default_decoded_complete.log) | 0 |
| Six actual-code tests, deploy, decoded | [log](verification_experiments/logs/actual_integration_deploy_decoded_complete.log) | 0 |
| Runtime external-trace/gas analysis | [log](verification_experiments/logs/analyze_final_runtime_traces_and_profile_gas.log) | 0 |
| Integration/source qualification, corrected | [log](verification_experiments/logs/qualify_final_private_integration_artifacts_corrected.log) | 0 |
| Original-tree preservation | [log](verification_experiments/logs/final_original_tree_preservation.log) | 0 |
| Read-only final-note/link/hash validation | [log](verification_experiments/logs/validate_final_verification_note.log) | 0 |

The [logger](verification_experiments/run_logged.py), [provenance/preservation script](verification_experiments/evidence.py), [artifact preparation](verification_experiments/prepare_private_artifacts.py), [local creation script](verification_experiments/ordinary_local_creation.py), [runtime analyzer](verification_experiments/analyze_runtime_evidence.py), [qualifier](verification_experiments/qualify_integration.py), and [read-only final validator](verification_experiments/validate_final_note.py) are retained. Earlier noncanonical failures are also retained: [initial CREATE RPC attempt](verification_experiments/logs/ordinary_full_hook_local_creation.log) rejected a null `to`; [initial fixture compilation](verification_experiments/logs/successful_intent_coverage_default_attempt1.log) hit an ambiguous `console2.log` overload; [initial qualification](verification_experiments/logs/qualify_final_private_integration_artifacts.log) used the semver/commit mismatch described above. Their corrected executions are separately named, not erased or counted as source defects.

## Remaining implementation and production gates

1. **F1 repair and true regressions:** decide the self-swap accounting policy, then capture price/tick/input-side global/liquidity **after modifications and immediately before the self-swap**; explicitly record once and update the block marker/clock before subsequent scoring snapshots. Re-run both signed directions and router no-double-record controls against the repaired source. Nothing in this pass implements or prices that fix.
2. **Deployment after changes:** remeasure both compiler-qualified **full-Hook deploy artifacts**, including every repair/carve-out. Establish mined CREATE2 flag-address deployment, dependency identity, flagged-pool initialization, and actual operation/settlement without `deployCodeTo`. Ordinary CREATE success and a tiny unchanged-code margin are not that integration proof.
3. **F2 follow-up:** prove a safe no-interior-change predicate or walk when capacity is enabled; test reverse direction, zero-liquidity endpoints with an interior island, protocol/dynamic fee cases, and broader rounding/region boundaries. Keep whole-grid encoded conservation separate from capacity/spatial attribution.
4. **F3 follow-up:** implement explicit public bucket/tick-range policy and errors; validate before arithmetic/raw loops, then retain valid-range lane/layout equivalence tests across supported modes. The invalid-input characterization is not a repaired API.
5. **Real dense-walk gate:** reproduce production step-limit behavior using a valid, genuinely dense real pool, with liquidity changes/holes after the cap. The [prior synthetic capped-walk evidence](foundry_traces_and_benchmarks.md#L314) and source-level F4 concern remain qualified; this small island does not establish real `MAX_STEPS=512` triggering or remaining-tail accuracy. Segment exhaustion and step exhaustion must not be called equivalent guarantees.
6. **Unchanged broader gates:** economic/statistical policy, payer/liveness/oracle behavior, manager compatibility, and production audit remain outside this verification. Preserve the separate recommendations in [assembly/Solar review](assembly_and_solar_review.md), [empirical traces/benchmarks](foundry_traces_and_benchmarks.md), and [meter/architecture innovations](meter_and_architecture_innovations.md); do not relabel proposals or passing characterization tests as production readiness.
