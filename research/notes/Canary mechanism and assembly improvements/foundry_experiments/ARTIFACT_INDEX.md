# Canary Foundry experiment artifact index

Main deliverable: [empirical traces and benchmarks](../foundry_traces_and_benchmarks.md). This index is selective: generated compiler artifacts and transaction traces remain in place, but hundreds of files are not individually enumerated.

## Canonical summaries and provenance

| Artifact | Purpose |
|---|---|
| [commands.jsonl](commands.jsonl) | Exact argv, cwd, explicit overrides, timing, exit codes, and raw-log paths; historical failures included. |
| [gas_calibration_and_profiles.json](gas_calibration_and_profiles.json) | Final 44,444,444-/200-run micro results; 45 Forge/receipt matches per profile; applied refunds, opcode costs, spans, and wrapper sizes. Supersedes earlier gas-label interpretations. |
| [opcode_dump_summary.json](opcode_dump_summary.json) | Parsed actual transient/blocked debug dumps, watched storage/transient operations, and per-frame memory high-water observations. |
| [source_integrity_and_versions.json](source_integrity_and_versions.json) | All 19 baseline-recorded original source/test/config hashes unchanged; installed compiler versions, dependency fingerprints, and copied meter integrity. |
| [hook_artifact_metadata.json](hook_artifact_metadata.json) | Distinguishes original qualified 0.8.26 Hook from unqualified 0.8.38; proves checkpoint bytecode-template equality and records runtime sizes. |

## Research harness sources and configs

- Actual-helper trace/probe harness: [config](trace_harness/foundry.toml), [actual mechanism wrappers](trace_harness/src/ActualMechanisms.sol), [mechanism/boundary assertions](trace_harness/test/MechanismProbes.t.sol).
- Actual `recordSwap` plus explicitly synthetic map: [wrapper/map](trace_harness/src/ActualSwapWalk.sol), [behavior/bounds/memory assertions](trace_harness/test/ActualSwapWalkProbes.t.sol).
- Optimized microbenchmarks: [config](benchmark_harness/foundry.toml), [common actual/plain/reference workloads](benchmark_harness/src/MicroWorkloads.sol), [micro gas/differential assertions](benchmark_harness/test/MicroBenchmarks.t.sol).
- Packing-controlled, research-only native transient reference: [implementation](benchmark_harness/src/PackedTransientReference.sol), [matched gas/differential assertions](benchmark_harness/test/PackedCacheComparisons.t.sol).
- Matched actual-Hook heartbeat checkpoints: [config](checkpoint_harness/foundry.toml), [counterfactual/assertions](checkpoint_harness/test/MatchedCheckpoint.t.sol), [copied original meter artifact](checkpoint_harness/out/CanaryMeter.sol/CanaryMeter.json).

The original sources are not copies modified by this experiment. Main library links: [TransientSlots](../../../../canary/src/lib/TransientSlots.sol), [BucketFeeMeter](../../../../canary/src/lib/BucketFeeMeter.sol), [PassageClock](../../../../canary/src/lib/PassageClock.sol), [MeterCore](../../../../canary/src/lib/MeterCore.sol).

## Canonical successful test and measurement logs

| Evidence | Logs |
|---|---|
| Original local baseline: 145 tests / 19 suites; 512 configured fuzz runs, oracle test reports 513 | [baseline_local_suite.log](logs/baseline_local_suite.log) |
| Actual-helper probes: 22 tests | [actual_helper_probes_debug_corrected.log](logs/actual_helper_probes_debug_corrected.log) |
| Actual isolated transaction-boundary probes: two tests | [actual_transaction_boundary_isolate.log](logs/actual_transaction_boundary_isolate.log) |
| Original integration meter gas: span overheads, six implementations | [original_meter_gas_isolate.log](logs/original_meter_gas_isolate.log) |
| Original Hook gas: span examples, original checkpoint calls unmatched | [original_canary_gas_isolate.log](logs/original_canary_gas_isolate.log) |
| Final gas fixtures: 14 tests per profile | [high runs](logs/micro_and_packed_gas_highruns_isolate.log), [200 runs](logs/micro_and_packed_gas_deploy_isolate.log) |
| Final differential fuzzing: three 128-run tests per profile | [high runs](logs/micro_and_packed_differential_highruns.log), [200 runs](logs/micro_and_packed_differential_deploy.log) |
| Final owned Anvil measurements: 51 scenarios per profile | [high runs](logs/anvil_highruns_packed_control.log), [200 runs](logs/anvil_deploy_packed_control.log) |
| Gas semantics/profile reconciliation: all 90 matched totals equal receipts | [gas_calibration_and_profile_analysis.log](logs/gas_calibration_and_profile_analysis.log) |
| Actual synthetic-map walk: seven probes per build | [debug](logs/actual_recordSwap_probes_debug_attempt1.log), [optimized](logs/actual_recordSwap_probes_optimized.log) |
| Matched checkpoints: four cases with endpoint/bucket/output assertions | [matched_checkpoint_isolate_verified_buckets.log](logs/matched_checkpoint_isolate_verified_buckets.log) |
| Source/compiler/dependency integrity | [source_integrity_and_versions.log](logs/source_integrity_and_versions.log) |
| Compiler-qualified Hook/code-size check | [hook_artifact_qualification.log](logs/hook_artifact_qualification.log) |
| Report gas-table, source-integrity, and local-link validation | [note_validation.log](logs/note_validation.log) |
| Validator's in-memory mutation/parser tests | [note_validator_selftests.log](logs/note_validator_selftests.log) |

## Named internal traces and opcode evidence

Named traces use actual imported helpers, solc 0.8.38 legacy/non-optimized codegen. Their frame gas is not optimized receipt gas.

- [Transient cache, consume/clear, and keyed accumulator](logs/decoded_actual_transient.log).
- [Blocked lane wrapping and unaligned head/body/tail range](logs/decoded_actual_blocked.log).
- [Clock persistence plus MeterCore origin/registration bits](logs/decoded_actual_clock_core.log).
- [Fenwick range via two exclusive-count prefixes](logs/decoded_actual_fenwick.log).
- [Actual recordSwap walking a synthetic gap and resumed island](logs/decoded_actual_recordSwap_gap.log).
- Actual debug opcode dumps: [transient_opcode_steps.json](logs/transient_opcode_steps.json) (~14.8 MB), [blocked_opcode_steps.json](logs/blocked_opcode_steps.json) (~10.7 MB).
- Dump command output: [transient](logs/actual_transient_opcode_dump_corrected.log), [blocked](logs/actual_blocked_opcode_dump.log); parsed analysis: [opcode_dump_analysis.log](logs/opcode_dump_analysis.log).

Historical named-trace commands also passed `--dump` placeholders without `--debug`; those placeholder JSONs were not emitted. They are not missing evidence being silently substituted: the separate debug commands produced the linked real opcode dumps.

## Final receipt, opcode, and RPC collections

- High-runs final collection: [anvil-highruns-packed-control1/](anvil-highruns-packed-control1/), [receipt table](anvil-highruns-packed-control1/receipts.csv), [RPC requests/responses](anvil-highruns-packed-control1/rpc.jsonl), [successful Cast opcode replay](anvil-highruns-packed-control1/cast-opcode-replay.log).
- 200-run final collection: [anvil-deploy-packed-control1/](anvil-deploy-packed-control1/), [receipt table](anvil-deploy-packed-control1/receipts.csv), [RPC requests/responses](anvil-deploy-packed-control1/rpc.jsonl), [Cast opcode replay](anvil-deploy-packed-control1/cast-opcode-replay.log).

Selected direct evidence:

| Scenario | High-runs result / raw opcode trace |
|---|---|
| Actual assembly cache roundtrip | [receipt/summary](anvil-highruns-packed-control1/ActualAssemblyCache-roundtrip.json), [trace](anvil-highruns-packed-control1/ActualAssemblyCache-roundtrip-trace.json) |
| Three-word native cache roundtrip | [receipt/summary](anvil-highruns-packed-control1/PackedTransientCacheReference-roundtrip.json), [trace](anvil-highruns-packed-control1/PackedTransientCacheReference-roundtrip-trace.json) |
| Storage roundtrip, applied refund calibration | [receipt/summary](anvil-highruns-packed-control1/PlainStorageCacheReference-roundtrip.json), [trace](anvil-highruns-packed-control1/PlainStorageCacheReference-roundtrip-trace.json) |
| Blocked first write / update / clear | [first](anvil-highruns-packed-control1/ActualBlockedPacked-first-write.json), [update](anvil-highruns-packed-control1/ActualBlockedPacked-update.json), [clear](anvil-highruns-packed-control1/ActualBlockedPacked-clear.json) |
| Blocked cold/warm / dirty-warm controls | [read twice](anvil-highruns-packed-control1/ActualBlockedPacked-read-cold-warm.json), [add twice](anvil-highruns-packed-control1/ActualBlockedPacked-first-dirty-update.json) |
| Full aligned range with each layout | [blocked](anvil-highruns-packed-control1/ActualBlockedPacked-read-256.json), [plain](anvil-highruns-packed-control1/ExistingPlainPacked-read-256.json), [sums](anvil-highruns-packed-control1/ActualBlockedSumsPacked-read-256.json), [Fenwick](anvil-highruns-packed-control1/ActualFenwickPacked-read-256.json) |
| Profile-sensitive packed-cache result | [200-run actual](anvil-deploy-packed-control1/ActualAssemblyCache-roundtrip.json), [200-run packed native](anvil-deploy-packed-control1/PackedTransientCacheReference-roundtrip.json) |

Each collection also retains deployment receipts, per-scenario `*-trace.json`, and node output. The local nodes were terminated; historical localhost endpoints are not live services. No fork or remote deployment occurred.

## Scripts and safe rerun behavior

| Script | Purpose / output safety |
|---|---|
| [run_logged.py](run_logged.py) | Exact command runner; refuses reused log names; records only explicit env overrides, never inherited env values. |
| [anvil_receipts.py](anvil_receipts.py) | Owned ephemeral Cancun node, bounded receipt waits, snapshots, saved RPC/receipt/opcode data; refuses existing run directories. Accepts profile plus fresh-run label. |
| [analyze_benchmarks.py](analyze_benchmarks.py) | Joins final Forge totals to receipts, calibrates refunds, records spans/cost histograms/runtime sizes; refuses existing report. |
| [analyze_opcode_dumps.py](analyze_opcode_dumps.py) | Parses actual debug dumps; refuses existing summary. |
| [prepare_checkpoint_artifact.py](prepare_checkpoint_artifact.py) | Copies the original meter artifact without recompiling/reimplementing it; protects existing output. |
| [collect_metadata.py](collect_metadata.py) | Tool/config/hash provenance; current script filters config fields and uses a minimal environment for metadata/help calls. |
| [verify_integrity.py](verify_integrity.py) | Original-file hashes, direct compiler versions, dependency source/package fingerprints, copied meter equality; refuses existing report. |
| [inspect_hook_artifacts.py](inspect_hook_artifacts.py) | Read-only version-qualified original/checkpoint artifact metadata, bytecode-template equality, and EIP-170 size comparison; refuses existing report. |
| [validate_note.py](validate_note.py) | Read-only audit of marked numeric tables, selected prose claims, saved receipt/log/artifact consistency, original hashes, and local links; `--self-test` runs in-memory mutation/parser tests. No rebuilding or network calls. |
| [scrub_help_log.py](scrub_help_log.py) | Security redaction of interpolated environment defaults in initial help output; not a benchmark-value rewrite. |

Exact successful command families and workspace/remapping cautions are in [the note's reproduction section](../foundry_traces_and_benchmarks.md#9-reproduction-and-exact-command-records). One-shot preparation/analysis outputs already exist; choose new labels for reruns instead of deleting prior artifacts or using force.

## Historical failed or superseded attempts

These are retained for honest provenance, not used as current successful measurements:

- [Original anchored selection](logs/original_decode_default_lock.log): no matching tests; [corrected selection](logs/original_decode_default_lock_corrected.log) ran the selected lock test.
- [Original debug compilation attempt](logs/original_decode_debug_attempt.log): stack-too-deep compile error, not a runtime failure.
- [Unsupported --no-isolate](logs/actual_helper_probes_debug.log) and [unsupported --debug + --decode-internal](logs/actual_transient_opcode_dump.log): installed-tool flag conflicts.
- [First micro compile](logs/micro_gas_highruns_isolate.log): research-only console overload error.
- [Early corrected micro run](logs/micro_gas_highruns_isolate_corrected.log), [early relabeled high-runs run](logs/micro_gas_highruns_isolate_relabelled.log), [early 200-run run](logs/micro_gas_deploy_isolate.log): preceding the packed control/final calibrated labels. Values are retained; use the final joined report for gas semantics.
- [First Anvil attempt](logs/anvil_highruns_receipts.log): immediate-receipt assumption failed. [High-runs retry](logs/anvil_highruns_receipts_retry1.log) and [200-run calibration](logs/anvil_deploy_receipts.log) succeeded before the final packed control was added.
- Prior directories [anvil-highruns/](anvil-highruns/), [anvil-highruns-retry1/](anvil-highruns-retry1/), and [anvil-deploy-calibration1/](anvil-deploy-calibration1/) are preserved, not merged into the final 51-scenario collections.
- [First checkpoint run](logs/matched_checkpoint_isolate_attempt1.log): passed but preceded the final intended-bucket assertions.
- [Earlier two-test differential run](logs/micro_differential_highruns.log): superseded by the three-test packed-control runs.
- [metadata_before.log](logs/metadata_before.log) contains sanitized metadata/help plus the baseline source fingerprints. Do not regenerate unfiltered inherited-env help/config output.

Generated out/cache trees remain in their respective harnesses and optimizer-specific directories. They are not original source edits, and no broad cleanup was performed.
