# Canary: empirical Foundry traces and gas benchmarks

**Date:** 2026-11-19. **Workspace:** `/Users/mac/Work/atrium-hack`. All experiments are local, under [`foundry_experiments/`](foundry_experiments/ARTIFACT_INDEX.md).

## Findings at a glance

- **The original local baseline passes:** 145 tests in 19 suites, with 512 configured fuzz runs. The network-dependent `ForkRealPool.t.sol` was excluded; one oracle fuzz test reports 513 runs in the raw log (see §1).
- **Packing, not “assembly everywhere,” is the defensible cache conclusion.** At 44,444,444 optimizer runs, the actual assembly cache roundtrip costs **24,854** gas versus **25,105** for an assembly-free, three-word packed reference. At 200 runs, that reference costs **25,277**, beating assembly's **25,400**. The much larger comparison against six high-level transient fields is packing/codegen-confounded.
- **Range-query layout and checkpoint work dominate these small cache differences.** A cold, aligned 256-bucket read costs **585,049** gas with actual blocked storage, **30,521** with actual block sums, and **23,921** with actual Fenwick storage. Their write costs differ substantially. Matched actual-Hook heartbeat checkpoints add **569,920–824,891** gas in the tested one-/two-/four-sleeve single-bucket cases.
- **The actual default step-bound fallback is not always liquidity-checked.** A synthetic `extsload` fixture makes `recordSwap(..., 128, 512)` skip later liquidity changes and produce a different capacity total from a 2,000-step run, while conserving fee-growth total. This characterizes the actual helper; it is **not** a real-PoolManager swap differential or an exploit demonstration.
- **Local tests are not a deployment proof.** The tested solc 0.8.26 Hook runtime is **32,813 bytes**, above EIP-170's 24,576-byte limit. Its test fixture uses `deployCodeTo`; successful tests do not establish ordinary deployment feasibility on chains enforcing that limit.

Evidence labels used below: **observed** = executed actual helper; **differential** = matched outputs in the specified tests; **measured** = the stated gas scope; **characterized** = behavior under an explicitly described fixture; **untested** = an improvement proposal, not a gain.

## 1. Scope, provenance, and test inventory

No original Canary implementation, test, or config was edited. The final integrity check matches all **19 baseline-recorded source/test/config hashes**. New Solidity wrappers import the unchanged originals; high-level cache references are explicitly research-only. Original `canary/out/` and cache updates were retained because the original test setup hardcodes meter artifact paths. There were no forced rebuilds, broad cache deletions, global installs, remote deployments, commits, resets, or reverts of user work.

### Toolchain and compilation boundaries

- Forge, Cast, and Anvil: **1.5.1-stable**, Foundry commit `b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`.
- Installed compilers actually used: **0.8.26+commit.8a97fa7a** and **0.8.38+commit.1835d247**. The unrelated `solc` on `PATH` reports 0.8.18; it is not the compiler for these results.
- All EVM measurements use **Cancun**. Harness configs are offline, with FFI disabled and a 300,000,000 local gas limit. These are not rollup data-fee estimates or a live-chain block-budget certification.
- [`trace_harness/foundry.toml`](foundry_experiments/trace_harness/foundry.toml): solc 0.8.38, optimizer off, legacy/non-IR codegen for readable internal frames. Its `bench` profile uses optimized IR at 44,444,444 runs.
- [`benchmark_harness/foundry.toml`](foundry_experiments/benchmark_harness/foundry.toml): solc 0.8.38, optimized IR, 44,444,444 runs by default and 200 in `deploy`; separate out/cache directories. Fuzz seed `0x1153`, 128 runs.
- [`checkpoint_harness/foundry.toml`](foundry_experiments/checkpoint_harness/foundry.toml): actual Hook/PoolManager compiled with solc 0.8.26, optimized IR at 44,444,444 runs; deploys a byte-identical copy of the original solc 0.8.38 meter artifact.

Dependency package versions recorded locally are forge-std **1.17.0**, v4-core **1.0.2**, Solmate **6.2.0**, and OpenZeppelin **5.0.2**. Root/dependency Git revisions could not be established from the copied/broken Git metadata and root's absent HEAD. Use the saved source/package fingerprints, not an invented revision: [`source_integrity_and_versions.json`](foundry_experiments/source_integrity_and_versions.json).

| Workload | Successful result | Canonical evidence |
|---|---|---|
| Original local suite | 145 tests, 19 suites, 0 failures; configured fuzz runs 512 | [Baseline](foundry_experiments/logs/baseline_local_suite.log) |
| Actual-helper debug probes | 22 tests, including two 256-run fuzz tests | [Probe log](foundry_experiments/logs/actual_helper_probes_debug_corrected.log) |
| Actual transaction-boundary probes | 2 tests under `--isolate` | [Boundary log](foundry_experiments/logs/actual_transaction_boundary_isolate.log) |
| Named internal traces | Five selected passing trace scenarios | [Trace index](foundry_experiments/ARTIFACT_INDEX.md#named-internal-traces-and-opcode-evidence) |
| Original meter gas fixtures | 12 tests / six implementations | [Meter gas](foundry_experiments/logs/original_meter_gas_isolate.log) |
| Original CanaryHook gas fixtures | 2 tests | [Hook gas](foundry_experiments/logs/original_canary_gas_isolate.log) |
| Final micro/control gas fixtures | 14 tests per optimizer profile | [High runs](foundry_experiments/logs/micro_and_packed_gas_highruns_isolate.log), [200 runs](foundry_experiments/logs/micro_and_packed_gas_deploy_isolate.log) |
| Micro/control differential fuzzing | Three tests, 128 runs each, per profile | [High runs](foundry_experiments/logs/micro_and_packed_differential_highruns.log), [200 runs](foundry_experiments/logs/micro_and_packed_differential_deploy.log) |
| Final owned Anvil runs | 51 measured transactions per profile, all successful | [High runs](foundry_experiments/logs/anvil_highruns_packed_control.log), [200 runs](foundry_experiments/logs/anvil_deploy_packed_control.log) |
| Actual `recordSwap` synthetic-map probes | Seven tests in both debug and optimized builds | [Debug](foundry_experiments/logs/actual_recordSwap_probes_debug_attempt1.log), [Optimized](foundry_experiments/logs/actual_recordSwap_probes_optimized.log) |
| Matched actual-Hook checkpoints | Four tests with bucket/output assertions | [Verified checkpoint log](foundry_experiments/logs/matched_checkpoint_isolate_verified_buckets.log) |

The baseline config sets 512 fuzz runs. Its `testFuzz_matches_exact_ratio(uint64)` oracle test reports 513; the other fuzz-test lines report 512. The raw count is preserved without inferring why it differs. Repeated runs are not additional distinct correctness tests. A passing fixture establishes only its tested assertions, not universal assembly safety.

### Compiler-qualified artifact check

<!-- audit: hook-artifacts -->
| Artifact used or checked | Compiler | Creation template bytes | Runtime template bytes |
|---|---|---:|---:|
| Tested original Hook, version-qualified | 0.8.26+commit.8a97fa7a | 34,229 | 32,813 |
| Checkpoint harness Hook | 0.8.26+commit.8a97fa7a | 34,229 | 32,813 |
| Original unqualified Hook, not the tested version | 0.8.38+commit.1835d247 | 34,227 | 32,811 |
| Actual PoolManager | 0.8.26+commit.8a97fa7a | 24,194 | 24,009 |
| Original/copied CanaryMeter | 0.8.38+commit.1835d247 | 18,138 | 17,402 |

The original test selects `CanaryHook.sol:CanaryHook:0.8.26`, corresponding to [`CanaryHook.0.8.26.json`](../../../canary/out/CanaryHook.sol/CanaryHook.0.8.26.json), **not** unqualified `CanaryHook.json`. The checkpoint Hook's creation and runtime templates match that qualified original byte-for-byte; the PoolManager runtime also matches. The entire copied meter artifact is byte-identical. Immutable substitution does not change these runtime lengths.

Qualification evidence: [`hook_artifact_metadata.json`](foundry_experiments/hook_artifact_metadata.json), [raw check log](foundry_experiments/logs/hook_artifact_qualification.log). Under [EIP-170](https://eips.ethereum.org/EIPS/eip-170), ordinary creation returning more than 24,576 bytes fails. No ordinary deployment of this oversized Hook was attempted here; the 200-run micro profile does **not** establish a smaller deployable full Hook.

## 2. Gas semantics: calibrated, not assumed

**Unless labeled otherwise, the micro tables report intrinsic-inclusive, refund-settled transaction gas.** They are not internal library-only costs.

The installed Forge's `lastCallGas()` returns the older five-word ABI. The harness decodes its shared prefix as `(uint64, uint64, uint64, int64, uint64)` and reads the second and fourth words. Empirical calibration establishes:

1. The second word, `gasTotalUsed`, is already refund-settled and includes transaction intrinsic gas.
2. The fourth word is the **applied/capped refund**, not the uncapped SSTORE refund counter.
3. **45 Forge workloads per profile match owned Anvil receipts exactly: all 90 differences are zero.** The 51 Anvil scenarios per profile include six additional layout controls not printed by Forge's micro fixtures.

For the identical high-runs cache roundtrip calldata, intrinsic gas is **22,208**. Summing opcode costs is valid here because each selected control is a single execution frame:

- Actual assembly: `22,208 + 2,646 = 24,854`, no refund.
- Packed assembly-free reference: `22,208 + 2,897 = 25,105`, no refund.
- Six-field transient reference: `22,208 + 6,012 = 28,220`, no refund.
- Storage reference: `22,208 + 68,889 = 91,097` gross; `91,097 − 18,219 = 72,878` receipt gas. The applied refund is capped; do **not** subtract it again from 72,878.

At 200 runs, the storage control is `91,421 − 18,284 = 73,137`. Earlier logs calling these Forge totals “gross” or the fourth word a “refund counter” are preserved but superseded. The calibrated report is [`gas_calibration_and_profiles.json`](foundry_experiments/gas_calibration_and_profiles.json); see also [the analysis log](foundry_experiments/logs/gas_calibration_and_profile_analysis.log).

Three other scopes must remain separate:

- **Inner execution spans:** `gasleft()` spans within a wrapper. They exclude transaction intrinsic gas and the subsequent `InnerGas` event, but include the measured Solidity/control-flow and any self-CALL overhead. They are not pure opcode minima or receipt gas.
- **Original integration-fixture overheads:** differences of the original tests' `_gasOf` / `_swapOn` `gasleft()` spans. These include caller/test scaffolding effects; they are not calibrated receipts.
- **Decoded debug frames:** non-optimized internal-frame gas useful for tracing mechanisms, not optimized gas comparisons.

`--isolate` matters: separate direct calls from a Forge test are separate top-level transactions. A `sequence()` wrapper and its nested calls still execute inside one transaction. Persistent state survives transaction boundaries; transient state does not. Anvil layout scenarios restore the same seeded persistent state between measurements and begin each transaction with a new cold-access set.

## 3. What the actual assembly/transient probes establish

### Transient cache, accumulator, lock, and ownership

Actual source: [`TransientSlots.sol`](../../../canary/src/lib/TransientSlots.sol). The probe wrappers are in [`ActualMechanisms.sol`](foundry_experiments/trace_harness/src/ActualMechanisms.sol), with assertions in [`MechanismProbes.t.sol`](foundry_experiments/trace_harness/test/MechanismProbes.t.sol).

| Actual behavior exercised | Observed result / boundary |
|---|---|
| Cache packing and signed decode | Three transient words: packed sqrt/tick/direction/set flag, full growth, and masked uint128 liquidity. `int24.min`, maximum-width values, and 256 fuzz cases roundtrip. Dirty upper bits are masked; tick is sign-extended. |
| Consume/clear | A successful take returns all cached fields; subsequent takes return the empty snapshot. All three slots are cleared even on an empty take. |
| Same-transaction lifetime | A nested self-CALL can consume a cache written earlier in that transaction. |
| Actual transaction boundary | Unconsumed cache and accumulator disappear before the next isolated transaction. |
| Revert journaling | Reverted writes restore the parent's prior snapshot/value; a reverted take rolls back all three clears. |
| Lock | Reentry reverts with `Reentered`; revert rollback and normal release permit subsequent guarded calls. |
| CALL / DELEGATECALL ownership | Separate contracts have independent stores. A delegatecalled implementation uses the proxy's store, not its own. |
| STATICCALL | Accumulator TLOAD succeeds. Cache writes, takes, and accumulator clears fail, including zero-valued TSTORE. |
| Signed accumulator edges | `int256.max + 1` wraps to `int256.min`; lanes follow two's-complement modular addition, not checked Solidity addition. |
| Hash scratch memory | `accSlot(key)` equals `keccak256(abi.encode(key, ACC))`; allocated sentinel payload, free pointer, and zero slot survive the tested scratch hashing. |
| Singleton overwrite | A second cache write replaces the first. The cache is last-writer-wins, not a keyed per-pool map or nested stack. |

The singleton observation identifies an integration assumption: one outstanding cache per owning contract. The probe exposes library behavior through research wrappers; it does **not** prove that production call paths permit harmful interleaving or reentry. `MeterCore.finishFrom` explicitly passes a caller's snapshot to a separate module because ordinary CALL does not share transient stores.

The [named transient trace](foundry_experiments/logs/decoded_actual_transient.log) shows actual `cacheSwapStart`, `takeSwapStart`, `accSlot`, `accAdd`, `accGet`, and `accTake` frames. Representative unoptimized internal gas is 426 for cache and 753 for take; do not substitute these for optimized micro receipt costs.

The actual [opcode dump](foundry_experiments/logs/transient_opcode_steps.json), parsed in [`opcode_dump_summary.json`](foundry_experiments/opcode_dump_summary.json), directly shows:

- `cacheSwapStart`: **three TSTOREs**.
- Each `takeSwapStart`, including an empty take: **three TLOADs + three TSTOREs**.
- Each observed TLOAD/TSTORE costs **100 gas**; clearing transient slots earns no storage refund.
- The cache take uses `SIGNEXTEND`; accumulator add/take use a keyed hash plus TLOAD/TSTORE.

### Packed storage, inclusive ranges, and clock/config bits

Actual sources: [`BucketFeeMeter.sol`](../../../canary/src/lib/BucketFeeMeter.sol), [`PassageClock.sol`](../../../canary/src/lib/PassageClock.sol), and [`MeterCore.sol`](../../../canary/src/lib/MeterCore.sol).

- **Independent uint128 lane wrapping:** large additions wrap each lane without carrying from token0 into token1. A two-update fuzz probe checks both lanes against an explicit modulo-2^128 reference.
- **Blocked head/body/tail:** the actual 64-bucket block-sum implementation returns `(6,15)` for inclusive `[2,200]` and `(1,6)` for `[2,2]` after overflow-edge updates. The first request traverses an unaligned head, full blocks, and a tail. Its Yul condition normalizes the modulo expression to Boolean form; bitwise `and` is not a Solidity logical `&&` substitute.
- **Fenwick:** `fenwickRange(2,200)` executes `fenwickPrefix(201)` minus `fenwickPrefix(2)`, returning `(12,20)` in the selected fixture. Prefix count is exclusive; range bounds are inclusive.
- **Clock persistence/config:** storing origin `−15,360`, then observing `−20 → 35 → 35` across blocks preserves registration/origin and yields five passages, one event, and reference tick 30. The 37 user bits survive zero-hysteresis, signed-tick, and packed-counter wrap probes.
- **Namespace / negative floor:** actual namespace hashing matches `keccak256(abi.encode(id, namespace))`; `originFor(-1,60,512)` and `originFor(-60,60,512)` both return `−15,420`, versus `−15,360` at tick zero.
- **Trusted-caller preconditions:** a bounded call to `fenwickAdd(type(uint256).max,...)` fails because `bucket+1` wraps to zero and the helper has no public-input guard. This is a deliberately invalid direct-helper fixture, not a demonstrated reachable production input.

Named evidence: [blocked](foundry_experiments/logs/decoded_actual_blocked.log), [Fenwick](foundry_experiments/logs/decoded_actual_fenwick.log), [clock/core](foundry_experiments/logs/decoded_actual_clock_core.log). The [blocked opcode dump](foundry_experiments/logs/blocked_opcode_steps.json) records cold/warm SLOAD and first/dirty SSTORE transitions; debug memory sizes there are frame-specific, not a global memory-safety proof.

## 4. Isolated microbenchmarks and packing-controlled comparison

The common wrappers are in [`MicroWorkloads.sol`](foundry_experiments/benchmark_harness/src/MicroWorkloads.sol). **Actual assembly** calls unchanged Canary helpers. **Existing plain packed storage** calls unchanged `BucketFeeMeterPlain.add/range`. **Six-field transient**, **storage cache**, and [`PackedTransientCacheReference`](foundry_experiments/benchmark_harness/src/PackedTransientReference.sol) are research-only controls, not substituted original implementations.

### Cache: same behavior, then same word representation

`roundTrip` writes a snapshot, takes/asserts it, takes/asserts the empty snapshot, and returns. `sequence` writes, overwrites, takes/clears, and takes empty within one transaction, with identical event markers. The packed reference uses three full-word native transient variables and the same packed bit representation; its compiler-assigned slot keys differ from the actual namespaced constants.

<!-- audit: cache-receipts -->
| Cache implementation | Roundtrip, 44,444,444 runs | Roundtrip, 200 runs | Sequence, 44,444,444 runs | Sequence, 200 runs |
|---|---:|---:|---:|---:|
| Actual assembly cache | 24,854 | 25,400 | 29,156 | 29,920 |
| Packed assembly-free reference | 25,105 | 25,277 | 29,353 | 29,643 |
| Six-field transient reference | 28,220 | 28,586 | 33,349 | 33,961 |
| Storage cache reference | 72,878 | 73,137 | 76,486 | 76,825 |

The high-runs assembly roundtrip saves **3,366** gas against six fields, but only **251** against the packed control; the sequence residual is **197**. At 200 runs, the packed control wins by **123** for roundtrip and **277** for sequence. These are whole matched wrapper-workload differences, not a syntax-only assembly proof: namespace materialization, value construction, optimizer/codegen, and dispatch still differ.

Both three-word implementations execute **6 TLOAD / 9 TSTORE** for roundtrip and **6 TLOAD / 12 TSTORE** for sequence, at both profiles. The high-runs six-field reference executes **27 / 18** and **32 / 24**, respectively. The large six-field comparison therefore should not be advertised as the intrinsic benefit of writing assembly.

<!-- audit: cache-standalone -->
| Transient implementation | First-only write, high runs | First-only write, 200 runs | Empty take next transaction, high runs | Empty take next transaction, 200 runs |
|---|---:|---:|---:|---:|
| Actual assembly cache | 22,927 | 23,068 | 21,970 | 22,171 |
| Packed assembly-free reference | 22,963 | 23,039 | 22,058 | 22,112 |
| Six-field transient reference | 23,818 | 23,942 | 23,188 | 23,315 |

The next-transaction take is empty because of EIP-1153 lifetime, not because the preceding cache call explicitly consumed it. First and overwrite transient operations have no persistent zero/nonzero pricing distinction.

**Inner execution-only spans**, not receipt gas:

<!-- audit: cache-spans -->
| Implementation / profile | First cache | Overwrite | Take + clear | Empty take |
|---|---:|---:|---:|---:|
| Actual assembly / high runs | 320 | 320 | 656 | 641 |
| Packed reference / high runs | 319 | 319 | 762 | 765 |
| Actual assembly / 200 runs | 419 | 425 | 859 | 844 |
| Packed reference / 200 runs | 331 | 337 | 786 | 789 |

The native reference was compiled/tested only under solc 0.8.38. Adopting it into the tested 0.8.26 Hook arrangement would require integration/compiler work. Compiler-assigned transient slots must also be reconciled with the surrounding contract layout. It is not a ready-made drop-in replacement.

### Packed persistent storage: first, update, clear, and cold/warm reads

Each fixture seeds bucket 7 with `(7,11)` before the measured transaction; bucket 8 is zero. Clearing adds the modular negatives so both lanes become zero. All rows below are **refund-settled receipt-equivalent gas**. A clear applies a 4,800-gas refund in each actual/plain row.

<!-- audit: packed-receipts -->
| Workload | Actual blocked, high runs | Existing plain packed, high runs | Actual blocked, 200 runs | Existing plain packed, 200 runs |
|---|---:|---:|---:|---:|
| First write to zero bucket 8 | 43,821 | 43,966 | 43,839 | 44,005 |
| Nonzero update to bucket 7 | 26,721 | 26,866 | 26,739 | 26,905 |
| Clear bucket 7 | 22,281 | 22,426 | 22,299 | 22,465 |
| One cold bucket read | 23,806 | 23,875 | 23,821 | 23,902 |
| Cold read of [0,255] | 585,049 | 600,418 | 588,124 | 603,505 |
| Read same bucket twice in one transaction | 28,061 | 28,199 | 28,240 | 28,402 |
| First write + dirty-warm update in one transaction | 47,840 | 48,130 | 47,970 | 48,302 |

Actual blocked storage addresses a bucket by `base + 1 + bucket`; the existing plain implementation uses a Solidity mapping. Both pack two uint128 lanes. The high-runs first/update residual is **145** gas and the single-read residual **69**; these include layout/hash/codegen differences, not solely assembly syntax.

The high-runs actual first write executes cold SLOAD **2,100** + already-warm zero-to-nonzero SSTORE **20,000**. The separate nonzero update executes SLOAD **2,100** + SSTORE **2,900**. A dirty, warm update within the same transaction has SLOAD/SSTORE at **100** each; do not price every SSTORE at 20,000.

### Existing aggregation layouts: read/write tradeoff, not a uniform winner

All full-range requests are the same cold aligned `[0,255]` read over the same sparse data, returning the seeded lanes. Block sums read four aggregate words; Fenwick's prefix at 256 reads its root node. The new bucket's block sum / some Fenwick ancestors are already nonzero from seeding bucket 7: the “new bucket” columns do **not** mean a pristine tree or first-ever block-sum write.

<!-- audit: aggregation-receipts -->
| Layout | Full read, high runs | Full read, 200 runs | Nonzero update, high runs | Nonzero update, 200 runs | New bucket, high runs | New bucket, 200 runs |
|---|---:|---:|---:|---:|---:|---:|
| Actual blocked, no sums | 585,049 | 588,124 | 26,721 | 26,739 | 43,821 | 43,839 |
| Existing plain packed | 600,418 | 603,505 | 26,866 | 26,905 | 43,966 | 44,005 |
| Actual blocked + sums | 30,521 | 30,572 | 31,799 | 31,835 | 48,899 | 48,935 |
| Actual Fenwick | 23,921 | 23,950 | 52,390 | 52,507 | 113,920 | 114,067 |

Measured range savings are large, but enabling sums/Fenwick increases swap-side writes. No net full-Hook saving is obtained by subtracting a read from an unrelated update or replacing the 512-bucket Hook workload with this 256-bucket control.

Additional high-runs **execution-only** controls are recorded by Anvil for all four layouts:

<!-- audit: storage-spans -->
| Layout | Cold single read span | Warm repeat span | First write span | Dirty-warm update span |
|---|---:|---:|---:|---:|
| Actual blocked, no sums | 2,955 | 953 | 22,818 | 910 |
| Existing plain packed | 3,024 | 1,022 | 22,963 | 1,055 |
| Actual blocked + sums | 3,049 | 1,047 | 27,896 | 1,188 |
| Actual Fenwick | 9,658 | 1,656 | 92,917 | 3,209 |

Warm/cold state access costs dwarf the small blocked-versus-plain residual. The Fenwick full aligned range is especially favorable; arbitrary narrow/misaligned ranges do not have its one-node read pattern.

### Actual accumulator and passage clock controls

<!-- audit: accumulator-receipts -->
| Actual accumulator workload | High runs | 200 runs |
|---|---:|---:|
| First write transaction | 21,531 | 21,592 |
| Read in next transaction, returns zero | 21,326 | 21,387 |
| Add / update / read / take / empty in one transaction | 29,403 | 29,871 |

The high-runs accumulator inner spans are **293 / 293 / 178 / 286 / 286** gas, respectively. Its transient opcode price does not have a cold surcharge.

<!-- audit: clock-receipts -->
| Actual clock workload | High runs | 200 runs |
|---|---:|---:|
| Initialize | 43,859 | 43,932 |
| New block, unchanged tick, no write | 24,013 | 24,045 |
| Record pending move | 26,992 | 27,053 |
| Count passages, first sqrtSum write | 50,250 | 50,343 |
| No-op after count | 24,025 | 24,057 |
| Read two clock slots | 26,359 | 26,391 |

These distinguish initialization, pending state, persisted passage work, and no-write observations instead of averaging them into a single “clock gas” figure.

### Code-size control

Runtime sizes include the common workload wrapper and its assertions/events; they are not standalone library deployment sizes.

<!-- audit: wrapper-sizes -->
| Wrapper | High runs, bytes | 200 runs, bytes |
|---|---:|---:|
| Actual assembly cache | 3,726 | 2,242 |
| Packed assembly-free cache reference | 2,399 | 1,596 |
| Six-field transient reference | 3,175 | 1,846 |
| Actual blocked packed | 1,768 | 1,218 |
| Existing plain packed | 1,786 | 1,240 |
| Actual blocked + sums | 2,064 | 1,457 |
| Actual Fenwick | 1,914 | 1,306 |

The packed assembly-free cache is smaller in both profiles. These measurements support compiler/profile sensitivity and a packing-first experiment, not a demonstrated deployment-size fix for the full Hook.

## 5. Original integration gas fixtures: one bucket, crossings, run-out, islands

**Scope: original `gasleft()`-span overhead over the fixture's corresponding no-hook pool, under `--isolate`. Not receipt gas and not assembly-only comparisons.** `blocked+capacity` enables an extra feature that lean/plain cases omit. Labels such as “fresh slots” are inherited from the original fixture's newly touched meter lanes, not a claim of a fresh deployment.

<!-- audit: original-meter-spans -->
| Original implementation / feature selection | First single bucket | Steady single bucket | Approx. 9-bucket crossing | Run out to bottom limit | Bottom-to-top through island |
|---|---:|---:|---:|---:|---:|
| Lean | 27,446 | 27,474 | 112,881 | 2,856,559 | 1,977,273 |
| Plain + transient | 29,408 | 29,727 | 114,536 | 2,845,029 | 1,999,384 |
| Plain + storage | 33,786 | 51,732 | 118,914 | 2,849,407 | 2,003,762 |
| Blocked + sums | 32,530 | 32,569 | 124,753 | 2,929,043 | 2,046,533 |
| Fenwick | 68,262 | 68,385 | 158,729 | 3,007,239 | 2,230,749 |
| Blocked + capacity | 34,039 | 34,076 | 163,506 | 5,187,918 | 3,250,936 |

The plain+transient path is not uniformly slower: its run-out example is lower than lean, while lean is lower for several other scenarios. The table measures full implementation/feature choices and existing fixture counterfactuals; it cannot attribute every difference to assembly.

The original [`CanaryHook.t.sol`](../../../canary/test/CanaryHook.t.sol) gas example reports **117,781** for a plain no-hook swap, **53,958** Hook/module overhead for a single-bucket swap, and **175,258** for an approximately five-bucket crossing. These are its `_swapOn` spans/differences, not the micro receipt scope.

Its original checkpoint example reports **212,132** without a new round and **875,495** with a checkpoint. Those calls change direction, price/reference, time, and pre-state. **Do not subtract them as a proven checkpoint delta.** The next section supplies a matched counterfactual instead. Raw original results remain in [meter gas](foundry_experiments/logs/original_meter_gas_isolate.log) and [Hook gas](foundry_experiments/logs/original_canary_gas_isolate.log).

## 6. Matched actual-Hook checkpoint counterfactual

[`MatchedCheckpoint.t.sol`](foundry_experiments/checkpoint_harness/test/MatchedCheckpoint.t.sol) inherits the original `CanaryHookBase` and uses the actual Hook, actual PoolManager, original meter artifact, and existing MockOracle. Setup uses 60-tick buckets, 512 buckets, blocked storage without sums/capacity, the original default gate settings, and seeded swaps in both input-token directions.

For each case, the test snapshots the identical pool/hook/token pre-state, measures a no-new-round swap, restores the snapshot, and calls `oracle.set` with the **same reference price**, changing only its round timestamp. The oracle update itself is outside the measured swap. Both swaps use the same direction, amount, block, and timestamp. The test asserts identical end sqrt price/tick, user token balances, meter growth, and last-swap block, plus additional recorded Hook writes in the checkpoint branch. Checkpoint bookkeeping is intentionally different; the assertions do not require all Hook state to remain identical.

**Measured scope: isolated `lastCallGas` intrinsic-inclusive, refund-settled totals, using the ABI calibrated in §2. These Hook cases were not independently replayed on Anvil.** All applied refunds are zero. Use the labeled swap totals below, **not** the multi-million aggregate `[PASS]` test gas that includes setup and both branches.

<!-- audit: checkpoint-receipts -->
| Sleeves / swap | Amount in | Verified tick path | No new round | Heartbeat checkpoint | Matched delta | Recorded Hook writes, no/new |
|---|---|---|---:|---:|---:|---|
| 1 sleeve, up / false | 1e18 | 28 → 41 | 170,606 | 740,526 | 569,920 | 1 / 14 |
| 2 sleeves, up / false | 1e18 | 26 → 39 | 170,506 | 830,736 | 660,230 | 1 / 21 |
| 4 sleeves, up / false | 1e18 | 23 → 34 | 170,478 | 995,369 | 824,891 | 1 / 35 |
| 2 sleeves, down / true | 2e19 | 26 → −222 | 293,090 | 945,320 | 652,230 | 1 / 21 |

Up/down denote price direction; false/true are `zeroForOne`. The first three cases assert both endpoint ticks are in `[0,60)`; the fourth asserts a real bucket change. Sleeve counts include the incumbent. Recorded writes are `vm.accesses(...).writes.length`, not an SSTORE opcode count.

These are matched **heartbeat** cases, not moving-reference oracle rounds, real Chainlink-cost estimates, epoch-settlement benchmarks, or universal steady-state checkpoint costs. The magnitude identifies checkpoint/range work as a more promising target than a few hundred cache gas. A changed checkpoint architecture or range cache still needs its own matched differential/gas test.

Evidence: [`matched_checkpoint_isolate_verified_buckets.log`](foundry_experiments/logs/matched_checkpoint_isolate_verified_buckets.log). The earlier `attempt1` log passed but did not yet assert the intended bucket movement; it is superseded for this claim.

## 7. Actual `recordSwap`: normal gaps, bounded fallbacks, and memory

The actual helper is imported unchanged. [`SyntheticV4ExtsloadMap`](foundry_experiments/trace_harness/src/ActualSwapWalk.sol) supplies explicitly synthetic bitmap/liquidityNet storage via the interface read by `StateLibrary`. It does not execute `PoolManager.swap` or derive exact fee growth from a real swap. [`ActualSwapWalkProbes.t.sol`](foundry_experiments/trace_harness/test/ActualSwapWalkProbes.t.sol) supplies the swap snapshot and exact total.

### What passed at normal/default bounds

- A zero exact total returns without map reads or meter writes.
- With liquidity removed at tick 60 and resumed at 180, path `0 → 240`, `maxSeg=128`, `maxSteps=512`, the gap's buckets receive no growth and the resumed island receives growth. Two positive segments conserve the exact `1e18` total; capacity matches the constant-positive-liquidity reference within two rounding units.
- `maxSeg=1` conserves total while collapsing all attribution into the first retained bucket; liquidity is still walked in this fixture.
- Zero segment/step bounds normalize to one. They do not allocate zero-length primary arrays or disable the bound.
- Allocated caller payload and the zero slot survive all seven instrumented actual-helper probes, in both compiler profiles.

The [named gap trace](foundry_experiments/logs/decoded_actual_recordSwap_gap.log) follows actual `recordSwap`, `_slots`, `_walk`, tick crossing, gap skipping, `_split`, and storage updates. This is useful actual-code execution evidence, but not a real-swap differential.

### Default `MAX_STEPS=512`: characterized limitation

The adversarial synthetic map initializes ticks 1–512 with zero liquidityNet, removes `L=1e18` at tick **513**, and resumes `2L` at tick **800**. The supplied path is `0 → 900`, width 60, span 16 buckets: **`maxSeg=128` is not exhausted**. Both runs start from the same snapshot and supplied exact growth `1e18`.

<!-- audit: walk-fallback -->
| Actual helper configuration | Returned segments | Total capacity | Distinct fixture storage reads |
|---|---:|---:|---:|
| maxSteps 512, maxSeg 128 | 9 | 18,446,744,073,709,551,611 | 514 |
| maxSteps 2000, maxSeg 128 | 11 | 16,904,410,929,450,640,756 | 518 |

The limited run reads neither the removal's liquidity slot at 513 nor the resumption's at 800; the longer run reads both. The limited run misses the resumed island's bucket attribution. Both fee-growth totals remain exactly `1e18`, but capacity differs because the tail uses current liquidity instead of continuing to check later changes.

This matches [`BucketFeeMeter._walk`](../../../canary/src/lib/BucketFeeMeter.sol#L328-L330)'s explicit code/comment: once out of steps, `xt = sw.sB` and the rest accrues at current liquidity in the current bucket. It conflicts with [`MeterCore.sol`](../../../canary/src/lib/MeterCore.sol#L24-L30)'s wording that the path beyond **either** bound is “still liquidity-checked.” Segment exhaustion and step exhaustion must not be described as equivalent guarantees.

**Classification:** actual-code synthetic-fixture characterization, confirmed in debug and optimized builds. **Not established:** reachability from a valid real-PoolManager liquidity arrangement and completed swap, comparison against actual v4 feeGrowthInside/capacity attribution, economic impact, or a production exploit. These are follow-up proof obligations, not conclusions supplied by the synthetic map.

### Allocation is already path-sized and capped

The original `_slots` uses `min(|bB−bA|+1, maxSeg)`, normalizing zero maxSeg to one. It is not blindly allocating 128 entries for every crossing.

<!-- audit: walk-allocation -->
| Path span / bound | Free-memory-pointer delta, bytes |
|---|---:|
| span 2, maxSeg 2 | 1,056 |
| span 2, maxSeg 128 | 1,056 |
| span 901, maxSeg 128 | 9,792 |
| span 901, maxSeg 256 | 17,984 |

These are wrapper-measured free-pointer deltas over the actual helper call with capacity disabled, **not** universal EVM memory high-water values, memory-expansion gas, or receipt savings. The capacity-enabled normal gap fixture has a 1,856-byte delta. Merely proposing path-sized arrays would duplicate existing code; any new memory improvement must beat this baseline with matched assertions.

Canonical raw numbers: [optimized walk probes](foundry_experiments/logs/actual_recordSwap_probes_optimized.log); corroboration: [debug walk probes](foundry_experiments/logs/actual_recordSwap_probes_debug_attempt1.log).

## 8. Prioritized follow-up ideas — not implemented or measured gains

| Priority | Follow-up | Why this evidence points there | Required proof before claiming improvement |
|---|---|---|---|
| P0 | Resolve step-bound accuracy policy and correct the public guarantee | Default 512 can stop before later liquidity changes; conserving total is weaker than correct per-range/capacity attribution. | Build a valid real-PoolManager dense-tick/gap swap, compare attribution and capacity against an independently justified reference, and cover both directions plus segment/step interactions. Decide explicitly between approximation, a safe alternate accounting path, or continued work; do not blindly remove the gas bound. |
| P0 | Establish ordinary deployment feasibility | Tested Hook runtime exceeds EIP-170; `deployCodeTo` is not that proof. | Measure full Hook bytecode under deployment-oriented profiles/module splits, retain functional tests, and test ordinary local creation under the target chain's size rules. Micro wrapper sizes are insufficient. |
| P1 | Optimize checkpoint range reads / deduplicate overlapping queries | Matched checkpoint increments dwarf packed-cache residuals; existing aggregate layouts make long reads far cheaper but increase writes. | Matched full-Hook state/swap/round tests with the actual 512-bucket grid, cold/warm accesses, sleeve count, overlap, and update costs. Preserve modulo lanes, snapshots, oracle semantics, and scoring. |
| P1 | Evaluate packing-first high-level transient code where the compiler permits | Three-word native control removes most of the six-field penalty, wins at 200 runs, and is smaller in both profiles. | Preserve namespaces/slot ownership, masks, signed decode, rollback and consume/clear behavior; integrate with the actual Hook/compiler arrangement and benchmark its full path. |
| P2 | Measure targeted walk math / write coalescing experiments | Crossings, capacity, and long paths dominate run-out/island gas; current cursor already caches bitmap/next-tick work and allocation is already capped. | A matched actual-code differential over rounding, protocol/dynamic fees, zero liquidity, tick-boundary conventions, bounds, and modulo totals. Any proposed algebraic or scratch-memory rewrite remains untested here. |
| P2 | Make singleton cache / helper preconditions explicit in integration tests | Overwrite and invalid direct-helper inputs are characterized, but harmful production reachability is not shown. | Exercise permitted multi-swap/module call graphs, contract ownership, rollback, and any supported nesting. Do not add a keyed stack or public guards without a demonstrated need and measured cost. |

No assembly patch, new range cache, alternate fallback, or full-Hook optimizer change was applied. Solar/static review and other researchers' work are outside this empirical note's claims.

## 9. Reproduction and exact command records

[`commands.jsonl`](foundry_experiments/commands.jsonl) preserves exact argv, working directory, explicit environment overrides, timing, exit code, and raw-log path for every recorded run. [`run_logged.py`](foundry_experiments/run_logged.py) refuses existing log names and never prints inherited environment values. The Anvil runner binds an ephemeral localhost port, uses unlocked local accounts, saves RPC requests/responses, and terminates its owned node in `finally`.

**Recorded successful command families** follow; default-profile commands had no `FOUNDRY_PROFILE` override. These are historical commands, not permission to overwrite existing logs/dumps. For reruns choose unused logger/dump names and a fresh Anvil run label. Keep all new artifacts inside `foundry_experiments/`.

**Working directory: `/Users/mac/Work/atrium-hack/canary`**

```sh
forge test --no-match-path test/ForkRealPool.t.sol --color never -vv
forge test --match-path test/Meter.t.sol --match-test test_gas --isolate --gas-report -vv --color never
forge test --match-path test/CanaryHook.t.sol --match-test test_gas --isolate --gas-report -vv --color never
```

**Working directory: `foundry_experiments/trace_harness`**

```sh
forge test --no-match-contract TransactionBoundaryProbes -vv --color never
forge test --match-contract TransactionBoundaryProbes --isolate -vvvv --decode-internal --color never
forge test --match-test test_trace_cache_take_accumulator_and_clear -vvvv --decode-internal --dump ../logs/transient_debug_steps.json --color never
forge test --match-test test_trace_blocked_packing_and_unaligned_head_body_tail -vvvv --decode-internal --dump ../logs/blocked_debug_steps.json --color never
forge test --match-test test_trace_clock_config_and_persisted_passages -vvvv --decode-internal --dump ../logs/clock_debug_steps.json --color never
forge test --match-test test_trace_fenwick_two_prefixes -vvvv --decode-internal --dump ../logs/fenwick_debug_steps.json --color never
forge test --match-test test_trace_cache_take_accumulator_and_clear --debug --dump ../logs/transient_opcode_steps.json --color never
forge test --match-test test_trace_blocked_packing_and_unaligned_head_body_tail --debug --dump ../logs/blocked_opcode_steps.json --color never
forge test --match-contract ActualSwapWalkProbes -vv --color never
FOUNDRY_PROFILE=bench forge test --match-contract ActualSwapWalkProbes -vv --color never
forge test --match-test test_trace_default_bounds_gap_is_skipped_and_island_gets_fees -vvvv --decode-internal --color never
```

The four decoded-trace commands included historical `--dump` placeholders, but without `--debug` did not emit those JSON files. Only the separate `--debug --dump` commands produced the retained opcode dumps. The raw manifest/logs distinguish this; the artifact index does not link nonexistent placeholder outputs.

**Working directory: `foundry_experiments/benchmark_harness`**

```sh
forge test --match-contract '^(MicroBenchmarks|PackedCacheComparisonBenchmarks)$' --isolate -vv --color never
FOUNDRY_PROFILE=deploy forge test --match-contract '^(MicroBenchmarks|PackedCacheComparisonBenchmarks)$' --isolate -vv --color never
forge test --match-contract '^(MicroDifferentialProbes|PackedCacheDifferentialProbes)$' -vv --color never
FOUNDRY_PROFILE=deploy forge test --match-contract '^(MicroDifferentialProbes|PackedCacheDifferentialProbes)$' -vv --color never
```

**Working directory: `foundry_experiments/checkpoint_harness`**

```sh
forge test --match-contract MatchedCheckpointBenchmarks --isolate -vv --color never
```

**Working directory: `foundry_experiments`**

```sh
python3 prepare_checkpoint_artifact.py
python3 anvil_receipts.py highruns packed-control1
python3 anvil_receipts.py deploy packed-control1
python3 analyze_opcode_dumps.py
python3 analyze_benchmarks.py
python3 verify_integrity.py
python3 inspect_hook_artifacts.py
python3 validate_note.py --self-test
python3 validate_note.py
```

Preparation/analysis reports are one-shot, non-overwriting outputs and already exist. Existing `packed-control1` directories intentionally cannot be reused. The corrected Anvil runner accepts `[highruns|deploy] [fresh-run-label]`; the successful final directories contain receipts, transaction opcode traces, deployment receipts, and [a successful Cast opcode replay](foundry_experiments/anvil-highruns-packed-control1/cast-opcode-replay.log). Replays need a new running local node, not the already-terminated historical endpoint.

For a new named trace without touching prior evidence, a logger invocation can be:

```sh
python3 '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/foundry_experiments/run_logged.py' repro_transient_trace_1 --cwd '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/foundry_experiments/trace_harness' --timeout 180 -- forge test --match-test test_trace_cache_take_accumulator_and_clear -vvvv --decode-internal --color never
```

Harness remappings contain this workspace's absolute paths; relocation requires adjusting only the copied research harnesses, not the original Canary config. The original tests must retain their required meter artifact path.

### Historical fixture/tool failures and superseded interpretations

| Attempt | What happened | Interpretation / replacement |
|---|---|---|
| Anchored original lock selection | Exit zero but no tests matched | Use [corrected selection](foundry_experiments/logs/original_decode_default_lock_corrected.log); not a passing test count. |
| Original debug-profile compilation | `Stack too deep` at `CanaryHook.sol:425:114` | [Failure log](foundry_experiments/logs/original_decode_debug_attempt.log); use the separate actual-helper non-IR trace harness. Not a runtime defect. |
| `--no-isolate` | Installed 1.5.1 rejects the flag | [Attempt](foundry_experiments/logs/actual_helper_probes_debug.log); default non-isolated mode is obtained by omitting `--isolate`. |
| `--debug --decode-internal` together | Installed 1.5.1 rejects the combination | [Attempt](foundry_experiments/logs/actual_transient_opcode_dump.log); named traces and opcode dumps are separate runs. |
| First micro gas compile | Unsupported `console2.log` overload | [Attempt](foundry_experiments/logs/micro_gas_highruns_isolate.log); fixed only in the research harness. |
| First Anvil receipt assumption | Automining had not yet published an immediate receipt | [Attempt](foundry_experiments/logs/anvil_highruns_receipts.log); bounded receipt waiting and fresh-run directories fixed the fixture. All owned nodes were terminated. |
| Early Forge total/refund labels | Totals labeled gross and refund labeled uncapped counter | Raw logs retained; receipt/opcode calibration in §2 supersedes those labels. |
| Initial checkpoint gas run | Passed without final bucket-movement verification | Use [verified-bucket run](foundry_experiments/logs/matched_checkpoint_isolate_verified_buckets.log), not `attempt1`, for the claimed single-/multi-bucket distinction. |

Metadata help output is sanitized because Foundry help/config can interpolate inherited API keys and RPC URLs. Do not reproduce unfiltered environment/config/help dumps; sanitization is a security exception, not a reason to relabel raw benchmark values.

### Reference documentation and artifact navigation

- [Foundry test reference](https://getfoundry.sh/reference/forge/test/), [test traces](https://getfoundry.sh/forge/tests/traces/), [gas tracking](https://getfoundry.sh/forge/gas-tracking/). Live docs may describe flags absent from installed 1.5.1; executed argv/logs govern this note.
- [EIP-1153](https://eips.ethereum.org/EIPS/eip-1153): transaction lifetime, call ownership, rollback, STATICCALL restrictions, and transient opcode pricing.
- [Solidity assembly documentation](https://docs.soliditylang.org/en/latest/assembly.html): narrow-value cleanup and memory-safe assembly obligations. Passing sentinel probes are not a formal proof of every assembly block.
- [EIP-170](https://eips.ethereum.org/EIPS/eip-170): ordinary runtime code-size limit.
- [Selective artifact index](foundry_experiments/ARTIFACT_INDEX.md), including canonical results, raw dumps/receipts, scripts, and historical attempts.
- [Read-only note/table/link validation script](foundry_experiments/validate_note.py), [in-memory validator tests](foundry_experiments/logs/note_validator_selftests.log), and [validation log](foundry_experiments/logs/note_validation.log). The validator checks all marked tables, selected prose claims, retained receipt/log/artifact consistency, original hashes, and local links; it does not formally verify every prose statement.
