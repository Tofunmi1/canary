# Canary assembly and Solar review

**Review date:** 2026-11-19. **Scope:** actual source inspection, mathematical word-layout checks, and verified Solar-backed Foundry lint invocation. This is not an audit, an EVM exploit reproduction, a gas benchmark, or a report of passing runtime tests.

## Bottom line and priorities

The manually reviewed packing, signed extraction, independent fee lanes, and scratch-memory use are sound under their stated production inputs. The most useful improvements are at the accounting and integration boundaries, not a wholesale assembly rewrite.

| Rank | Recommendation | Evidence / confidence | Main tradeoff |
| --- | --- | --- | --- |
| 1 | Explicitly meter hook-initiated swaps and update `lastSwapBlock`. | **Confirmed source-level instrumentation gap:** Canary's intent swap is a v4 self-call, which skips both swap callbacks. See F1. | Additional reads and one module call on the intent path; avoid double recording ordinary router swaps. |
| 2 | Make the capacity fast path conditional on a proof of no liquidity changes, not equal endpoint liquidity. | **Confirmed invalid inference; impact conditional on capacity being enabled and interior crossings.** See F2. | A bitmap check or liquidity walk can cost more than the current shortcut. |
| 3 | Validate public read ranges before entering raw storage loops. | **Confirmed missing validation:** invalid bucket indices can read summary nodes or unrelated slots; extreme ranges can exhaust caller gas. See F3. | Cheap wrapper checks; no need to check every hot-path node. |
| 4 | Distinguish segment-cap and step-cap approximation, and expose capped attribution to consumers. | **Confirmed fallback/comment mismatch; actual occurrence was not runtime-tested.** See F4. | Keep bounded swap work; an explicit quality flag or unattributed tail requires an API/storage design decision. |
| 5 | Specify and test the cache's single-outstanding-frame invariant and contract ownership. | **Conditional composition concern, not a demonstrated current reentrancy exploit.** See F5. | Keying/stacking or rejecting overlapping frames adds work or changes composability. |
| 6 | Retain justified assembly, use the existing plain baseline as a limited differential oracle, and make the source/tooling pipeline reproducible. | **Engineering recommendation:** preserve memory-safe boundaries, fix source visibility, pin provenance, and triage rather than blindly obey lint. | Only replace assembly after equivalent-input, equivalent-profile measurements; baseline is lean-only. |

No finding below is presented as a reproduced theft, a demonstrated live exploit, or evidence that all inline assembly is safe.

## 1. Actual scope, ownership, and source provenance

Reviewed implementations:

- [`canary/src/lib/TransientSlots.sol`](../../../canary/src/lib/TransientSlots.sol): swap-start cache, transient lock, keyed accumulator helpers.
- [`canary/src/lib/PassageClock.sol`](../../../canary/src/lib/PassageClock.sol): packed clock/config word and adjacent `sqrtSum` slot.
- [`canary/src/lib/BucketFeeMeter.sol`](../../../canary/src/lib/BucketFeeMeter.sol): Fenwick/blocked layouts, wrapping lanes, liquidity replay, capacity and bounded fallback.
- [`canary/src/lib/MeterCore.sol`](../../../canary/src/lib/MeterCore.sol): namespace derivation, signed grid origin, start/finish, fee-growth subtraction.
- [`CanaryMeterHook.sol`](../../../canary/src/CanaryMeterHook.sol), [`CanaryMeter.sol`](../../../canary/src/CanaryMeter.sol), and [`CanaryHook.sol`](../../../canary/src/CanaryHook.sol): real callers, callback coverage, module access control, read APIs, intent swaps, and the actual vault lock.
- The real plain alternatives are under [`canary/src/research/`](../../../canary/src/research/), not a presumed root-level research implementation. Existing test source was inspected, especially [`canary/test/Meter.t.sol`](../../../canary/test/Meter.t.sol).
- Relevant supplied v4 implementations were checked directly: `StateLibrary`, `Hooks`, `ParseBytes`, `Extsload`, `BalanceDelta`, `BeforeSwapDelta`, `TickBitmap`, `FullMath`, and PoolManager swap/unlock ordering.

The read-only inventory scans **46 Solidity files** across `canary/src`, `canary/test`, root `src`, and root `test`. It finds **19 own assembly blocks**, all in the four `canary/src/lib` libraries: 8 transient helpers, 5 clock blocks, 4 bucket-storage blocks, and 2 MeterCore blocks. All 19 use `assembly ("memory-safe")`. No own raw `mcopy(...)` or `calldataload(...)` implementation was found in that corpus. Dependencies and compiler-generated copies are a different scope; for example, supplied v4 `Extsload` does use `calldataload`.

Evidence: [initial opcode inventory](assembly_solar/source_opcode_inventory.txt) and the comment-filtered [handoff inventory / mathematical checks](assembly_solar/static_review_checks.txt). This is a text inventory, not a parser-level completeness proof.

**Preservation:** no pre-existing project source, test, configuration, dependency, normal `out/`, or normal cache was edited by this review. All additions are in this notes folder. The **18 snapshotted own source/test files match their pre-review SHA-256 hashes**: [before](assembly_solar/source_hashes_before.json), [after](assembly_solar/source_hashes_after.json), and [verification output](assembly_solar/static_review_checks.txt). Additional [handoff hashes](assembly_solar/additional_handoff_hashes.json) identify reviewed dependency/config bytes, but are not an earlier baseline.

Local dependency Git revision queries failed: v4-core and forge-std had no resolvable `HEAD`; the nested OpenZeppelin Git directory was missing. See [exact failures](assembly_solar/dependency_commits.txt). Therefore “the supplied manager/source” below means the bytes inspected here, **not a verified upstream dependency commit**.

**Source visibility trap:** `git check-ignore -v` confirms that `canary/.gitignore:3:lib/` also ignores **`canary/src/lib/`**, including all four own assembly libraries. A directory search that honors Git ignores can miss the most important code. Anchor the dependency ignore to `/lib/` in a separately authorized change, and ensure the own libraries are versioned. The ignore file was not changed here. [Read-only evidence](assembly_solar/gitignore_check.txt).

## 2. Solar actually invoked: versions, configuration, commands, and results

### Verified integration, not a guessed CLI flag

Installed `forge` and `cast` are **1.5.1-stable**, commit **`b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2`**, from `/Users/mac/.foundry/bin/`. A standalone **`solar` executable is absent from PATH**. No installation or global environment change was attempted. [Version log](assembly_solar/tool_versions.txt).

The exact installed Forge commit's source verifies the alternative invocation:

1. [`crates/forge/src/cmd/lint.rs`](assembly_solar/foundry_lint_cmd.rs), lines 109–130, first obtains solc compile output, explicitly creates **`solar::sema::Compiler`**, enables import resolution, parses sources, and calls the Solidity linter.
2. [`crates/lint/src/sol/mod.rs`](assembly_solar/foundry_lint_sol_mod.rs), lines 252–283, lowers ASTs and runs early AST and late HIR lint passes.
3. [`Config::solar_project`](assembly_solar/foundry_config_lib.rs), lines 1066–1074, replaces output selection with **ABI only**. Its implementation does produce ABI artifacts despite its “in-memory” doc comment; isolation therefore matters.
4. The exact-commit [Cargo.toml](assembly_solar/foundry_cargo.toml) and [Cargo.lock](assembly_solar/foundry_cargo.lock), especially the `solar-compiler` entry around lines 9536–9538, identify **Solar 0.1.8**, revision **`1f2806951b5c6a166edd975ebd797a3ebd5ff9f1`**. This version is derived from Forge's verified build dependency, not a standalone `solar --version` result.

Official source URLs and fetch failures are retained in [the source-fetch log](assembly_solar/official_source_fetches.txt). The first guessed `crates/lint/src/linter.rs` URL returned 404; the correct `linter/mod.rs` was subsequently fetched. This does not affect the successful lint invocations.

### Compiler/EVM settings that actually apply

[`canary/foundry.toml`](../../../canary/foundry.toml) and the [resolved Canary config](assembly_solar/canary_config.json) specify:

| Setting | Canary default / this lint's project configuration |
| --- | --- |
| Compiler selection | `auto_detect_solc = true`; no fixed `solc` override |
| EVM | **Cancun**, required for EIP-1153 operations |
| Codegen configuration | `via_ir = true`, optimizer enabled, **44,444,444** optimizer runs |
| Metadata | `bytecode_hash = "none"` |
| Lint policy | No severity/exclusion/ignore filter; `deny = "never"`, so warnings do not force failure |
| Existing ignored compiler diagnostics | Includes `transient-storage`, code size, init-code size, and license warnings |

The installed Foundry-managed compiler inventory is under **`/Users/mac/Library/Application Support/svm/`**:

- `0.8.38+commit.1835d247`: own meter and plain-reference compilation groups.
- `0.8.26+commit.8a97fa7a`: PoolManager-pinned test compilation group, including CanaryHook's older-compiler path.
- `0.7.6+commit.7338295f`: installed, **not used by these lint runs**.

The unrelated `solc` on PATH is **0.8.18+commit.87f61d96**, not the compiler reported by these Forge runs. [Authoritative macOS inventory](assembly_solar/macos_solc_versions.txt). The earlier `installed_solc_versions.txt` is an incomplete initial lookup, not evidence that SVM compilers were absent.

The root project's [resolved config](assembly_solar/root_config.json) instead selects **Istanbul** and 800 optimizer runs. Thus running from the wrong project root would not represent Canary. Both generated config snapshots have their API-key field redacted; [redaction record](assembly_solar/config_snapshot_redaction.txt). No source configuration or environment file was changed.

The deploy profile changes optimizer runs to **200**. The debug profile disables both via-IR and optimization for readable `--decode-internal` traces. Those profiles change generated bytecode; debug traces cannot establish production gas savings. This reviewer did not run those traces or gas experiments.

### Exact successful lint commands

All three commands ran with working directory `/Users/mac/Work/atrium-hack/canary`. Each used `--no-cache --offline` and a distinct output/cache path entirely within the new review folder:

```sh
forge lint --root /Users/mac/Work/atrium-hack/canary --out '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_src_out' --cache-path '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_src_cache' --no-cache --offline --color never /Users/mac/Work/atrium-hack/canary/src

forge lint --root /Users/mac/Work/atrium-hack/canary --out '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_test_out' --cache-path '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_test_cache' --no-cache --offline --color never /Users/mac/Work/atrium-hack/canary/test

forge lint --root /Users/mac/Work/atrium-hack/canary --out '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_assembly_out' --cache-path '/Users/mac/Work/atrium-hack/research/research_notes/Canary mechanism and assembly improvements/assembly_solar/lint_assembly_cache' --no-cache --offline --color never /Users/mac/Work/atrium-hack/canary/src/lib
```

| Target | Reported solc input groups | Solar/Foundry lint output | Exit / full log |
| --- | --- | --- | --- |
| `canary/src` | 41 files with 0.8.38 | 93 lint diagnostics: 54 warnings, 39 notes; 5 separate solc warnings | **0** — [source log](assembly_solar/forge_lint_canary_src.txt) |
| `canary/test` | 67 files with 0.8.38; 83 with 0.8.26 | 93 lint diagnostics: 45 warnings, 48 notes; 5 separate solc warnings | **0** — [test-source log](assembly_solar/forge_lint_canary_test.txt) |
| `canary/src/lib` | 27 files with 0.8.38 | No emitted diagnostics | **0** — [library log](assembly_solar/forge_lint_assembly_libraries.txt) |

These are **lint/front-end compilation runs**, not `forge build`, test execution, deployment, or bytecode compilation evidence. A recursive audit of the isolated artifacts found **no nonempty bytecode fields** in 43 source-output JSON files, 184 test-output JSON files, and 26 library-output JSON files. [Artifact audit](assembly_solar/lint_artifact_audit.txt). Logged elapsed times are command observations, not a Solar-vs-solc benchmark.

### Diagnostics triage

Exact locations are retained in the parsed [source diagnostics](assembly_solar/forge_lint_canary_src.txt.diagnostics.json) and [test diagnostics](assembly_solar/forge_lint_canary_test.txt.diagnostics.json). These JSON files summarize the saved human-readable logs; they are not a claim that the commands used native JSON emission.

| Source lint | Count | Interpretation |
| --- | --- | --- |
| `unsafe-typecast` | 51 | Mixed: safe constants/sign-guarded conversions and casts needing domain bounds. Not 51 established bugs. |
| `erc20-unchecked-transfer` | 3 | Real ignored Boolean returns at `CanaryHook.sol:259`, `:260`, and `:566`; token behavior determines impact. |
| Immutable naming | 25 | Style, not a vulnerability. |
| Variable naming | 4 | Style. |
| `unwrapped-modifier-logic` | 3 | Code-organization/codesize suggestion, not a lock bypass. |
| `asm-keccak256` | 2 | Gas suggestions at EIP-712 hashing, not proof that assembly is faster or safer. |
| `named-struct-fields` | 5 | Maintainability suggestion. |

Specific useful distinctions:

- `ChainlinkRefOracle.sol:40–41` converts `a` to `uint256` **after `a <= 0` returns**, so the sign conversion is justified. Constant `WAD = 1e18` conversions to `int256` are also within bounds.
- Signed conversions of computed NAV ratios or arbitrary `uint256` parameters are **not automatically safe merely because they are 256 bits**: `int256(x)` needs `x <= type(int256).max`. These require a separate parameter/economic-domain review; this assembly review does not certify all of them.
- Positive/sign-guarded int128-to-uint128 casts in settlement/bookkeeping should not be confused with arbitrary truncation. However, **negating `type(int128).min` in int128 can itself revert**; sign checks alone do not prove the surrounding arithmetic safe at that extreme. No such runtime case was instantiated here.
- The ignored exit transfers are particularly worth a separate SafeERC20/false-return-token test: shares are reduced before those transfers. At `_pay`, a failed transfer may instead make manager settlement fail; it is not automatically the same failure mode as an exit. These are adjacent source findings from lint, not a completed token-security audit.
- The pinned high-severity ERC20 lint explicitly matches interface signatures and warns that it does not prove full ERC20 behavior: [rule implementation](assembly_solar/official_crates_lint_src_sol_high_unchecked_calls.rs).
- Test-source counts are 43 typecasts, 2 divide-before-multiply warnings, 2 unsafe-cheatcode notes, 3 immutable-name notes, 13 variable-name notes, 1 function-name note, 28 named-struct-field notes, and 1 unused import. Divide-before-multiply locations are `test/ForkRealPool.t.sol:63` and `test/CanaryMath.t.sol:100`; the cheatcode notes are at `CanaryMath.t.sol:25` and `:70`. None is a test execution result.
- Both broad runs emitted four OpenZeppelin `6335` future-keyword warnings for identifiers named `error`, and one `2424` deprecated NatSpec memory-safe annotation warning. These are dependency/compiler maintenance issues, not evidence of Canary memory corruption.

### What Solar did not establish

The checked [Solar 0.1.8 README](assembly_solar/solar_pinned_readme.md), lines 128–140, lists type checking, static analysis, and backend work as incomplete. The integration here parses/lowers Solidity and executes selected lint heuristics; it is not a verifier for storage bounds, Yul arithmetic, memory-safety annotations, or EIP-1153 call-frame correctness.

In particular, the pinned [`incorrect-shift` rule](assembly_solar/official_crates_lint_src_sol_high_incorrect_shift.rs), lines 15–39, examines **Solidity binary `<<`/`>>` expressions**, heuristically flagging a literal left operand and nonliteral right operand. It does **not** implement validation of argument order in Yul `shl(shift, value)` or `shr(shift, value)` calls. Thus the clean library lint output does not validate the library's Yul shifts or masks.

Existing `forge-lint: disable-*` comments are honored, including several justified width/sign/clamp conversions in these libraries. Gas/codesize passes are deliberately not applied to test/script paths by the pinned linter. `deny = "never"` also means exit 0 is compatible with warnings. These are important limits on interpreting a “clean” or “successful” lint run.

## 3. Assembly correctness and invariants worth preserving

### Swap-start packing and signed extraction

[`TransientSlots.sol:25–55`](../../../canary/src/lib/TransientSlots.sol#L25) packs:

| Bits | Field | Source handling |
| --- | --- | --- |
| 0–159 | `sqrtPriceX96` | Input and output masked to 160 bits. |
| 160–183 | `tick` | Stored low 24 bits; read with **`signextend(2, shr(160, w))`**. |
| 184–253 | Unused | Packing leaves these bits zero. |
| 254 | `zeroForOne` | `iszero(iszero(...))` canonicalizes any nonzero word to 1. |
| 255 | Set flag | `shr(255, w)` yields canonical 0/1. |

Liquidity is separately masked to 128 bits on write. The unmasked liquidity read is justified by that producer invariant; no other production writer to the slot was found. `growthX128` occupies a full word. `signextend(2, ...)` correctly discards the flag bits and restores negative int24 values; merely shifting/casting without signed cleanup would not be equivalent in Yul.

`MeterCore.loadOrigin` similarly uses `signextend(2, u)` to ignore the registration flag above the low 24 bits and recover a negative origin. `originFor` deliberately floors negative ticks to bucket boundaries; its divide-then-multiply is intended rounding, not an accidental precision-loss pattern. Production constructors constrain width, bucket count, and total grid span before it is used.

The supplied v4 packed deltas have a different semantic layout: **high signed int128 / low signed int128**, not two unsigned fee lanes. [`BalanceDelta.sol`](../../../canary/lib/v4-core/src/types/BalanceDelta.sol#L14) and [`BeforeSwapDelta.sol`](../../../canary/lib/v4-core/src/types/BeforeSwapDelta.sol#L9) correctly extract the upper lane with **`sar(128, ...)`** and the lower lane with **`signextend(15, ...)`**. BalanceDelta addition/subtraction operates on extracted lanes and uses checked `toInt128` conversion; adding entire packed signed words would not preserve those semantics.

### Fee lanes, bounds, and deliberate precision loss

[`BucketFeeMeter.sol:68–149`](../../../canary/src/lib/BucketFeeMeter.sol#L68) stores unsigned token0 growth low and token1 growth high. Each increment is masked, low-lane addition is masked before recombination, and high-lane addition starts from `shr(128, w)` separately. **A token0 carry cannot increment token1.** Prefix/range accumulation and subtraction are independently modulo `2^128`.

Good choices to preserve:

- Fenwick updates are 1-based and advance by `i & -i`; prefix reads clear the lowest set bit. With production `0 <= bucket < n` and bounded positive `n`, these indices progress and remain in the intended node region.
- Blocked summaries occupy a distinct region at `base + 1 + n + blockIndex`.
- The head-loop condition correctly converts `mod(i, 64)` to Boolean before bitwise Yul `and`. This avoids the classic `and(1, 2) == 0` error; the existing head-loop regression test targets it.
- Writes receive bucket indices from `bucketOf`, which clamps to edge buckets. Current production writes do not expose arbitrary caller-supplied storage offsets.
- `MeterCore.finishFrom` subtracts global X128 growth **unchecked modulo `2^256`**, then shifts to X96. It does not subtract already-shifted endpoints.
- `_split` gives the rounding remainder to the last entry, preserving the **masked X96 total** across credited buckets even when attribution is approximate.
- The walk allocates at most 128 entries in production, normalizes zero helper limits to at least one, and checks entry capacity before incrementing `w.n`. Its Solidity arrays are not raw assembly-indexed memory buffers.
- `FullMath.mulDiv` handles wide intermediate products; its denominator/result preconditions still matter. Under valid positive v4 sqrt prices and a monotone path, total input-per-liquidity weights are bounded; zero-liquidity stretches are skipped before capacity division.

Do not oversell exactness:

- Per-swap `>> 32` discards fractional X96 units. Summing per-swap floors differs from flooring a whole-window total, by at most one unit per swap in this downscaling step. Additional replay/split rounding is separate.
- `recordSwap` masks the swap total to 128 bits; every lane is a **modular accumulator**. To recover an ordinary nonmodular range-window delta without ambiguity, bound the **aggregate growth of the queried range** below `2^128`, not merely each individual bucket's growth. That operational horizon is not enforced by the library.
- Raw `base + offset` arithmetic is modulo `2^256` and has no Solidity storage-bound check. Namespaced hashes plus bounded offsets are collision-resistant layout design, not mathematical impossibility of collision or access control.
- `_crossTick` assumes the supplied manager's authentic liquidity map keeps `L` in uint128. Its negative-result clamp does not validate every possible broken map: an excessively large positive `L` would truncate at the uint128 cast. This is a conditional incompatible-manager concern, not a defect demonstrated with the supplied manager.

### Packed clock and skipped-write semantics

[`PassageClock.sol:23–32`](../../../canary/src/lib/PassageClock.sol#L23) partitions the word as follows: int24 reference at 0–23, int24 pending tick at 24–47, uint40 pending block at 48–87, uint64 passages at 88–151, uint32 reversals at 152–183, uint32 events at 184–215, two-bit direction at 216–217, **37 user bits at 218–254**, and initialized at 255.

The counter-clearing literal shifted by 88 covers exactly **88–217**; it does not clear the user's origin/registration bits. The separate pending mask covers exactly **24–87**. Initialization and `setUser` preserve the appropriate neighboring fields. Signed ticks are restored before signed comparisons/subtraction.

For canonical int24 ticks and positive `h`, `n*h <= |pending-ref| < 2^24`; the new reference lies between the prior reference and pending tick. Therefore the reference remains int24 and `n * uint160(sqrtPrice)` fits uint256. TickMath midpoint clamping is sensible defensive behavior. Counters deliberately wrap at their declared widths; `sqrtSum` wraps modulo `2^256` in assembly. Pending block comparison is modulo `2^40`.

The skipped write when `n == 0` and the tick equals pending is **semantically valid with the production immutable hysteresis**: the old pending block can remain stale, but later recounting the same pending tick against the unchanged reference still counts zero. It is not itself a clock bug. It would deserve fresh analysis if a future caller changes hysteresis between observations.

One narrow-input hardening opportunity if `observe` becomes a generalized assembly-facing API: it uses raw `h` in Yul division/multiplication without masking it to uint24. Current callers pass the constructor-decoded immutable; no dirty-high-bit production path was established. Explicit `h := and(h, M24)` would make the local assumption clearer. Yul `div(x, 0)` yields zero, so the assembly helper counts nothing for `h = 0`; production constructors reject zero, whereas plain Solidity division would revert.

### Memory-safe annotations

Own blocks either use stack values and storage/transient opcodes only, or use sanctioned scratch memory:

- `MeterCore.slot` and `TransientSlots.accSlot` write exactly **`0x00` and `0x20`**, then hash `0x00..0x3f`.
- `TransientSlots.enter` writes the four-byte error selector right-aligned in `mstore(0x00, selector)` and reverts from **`0x1c` for 4 bytes**. `cast sig 'Reentered()'` independently confirms **`0xb5dfd9e5`**.
- No own block writes the free-memory pointer at `0x40` or zero slot at `0x60`, or fabricates a Solidity dynamic-array pointer.

All **eight namespace literals** were independently verified as `cast keccak(namespace) - 1`, including the five transient constants and MeterCore's meter/clock/capacity constants. [Exact commands and matches](assembly_solar/namespace_and_error_checks.txt).

These uses support keeping the `memory-safe` annotations, particularly with via-IR. The annotation is an optimizer contract, **not a check of storage bounds, arithmetic, ownership, or reentrancy**.

The supplied [`Hooks.callHook`](../../../canary/lib/v4-core/src/libraries/Hooks.sol#L131) also illustrates good return handling: it allocates a result buffer, advances the free-memory pointer with padding, copies returndata, checks selector/length, then checks the exact 96/64-byte formats before relevant fee/delta parsing. Do not conflate that guarded parser path with F6's unchecked dynamic-array length assumption.

### Executed mathematical probes, not EVM tests

The new standard-library-only [`static_review_checks.py`](assembly_solar/static_review_checks.py) ran successfully and only read project files. [Command/output](assembly_solar/static_review_checks.txt) records:

- 252 swap-cache dirty-word packing/extraction cases, including negative int24 boundaries.
- 256 clock-mask preservation cases and complete nonoverlapping 256-bit field coverage.
- 25 signed int128 lane combinations and 1,000 independent unsigned-lane additions, plus an explicit low-lane carry example.
- Algebraic invalid-index/summary-alias checks, a rational capacity counterexample, and a per-swap downscaling example.

These probes check the stated arithmetic model. They neither execute the Solidity implementation nor demonstrate EVM gas exhaustion, reentrancy, or a financially meaningful exploit.

## 4. Findings and concrete follow-up

### F1 — Hook-initiated intent swaps are not metered

**Confirmed source-level behavior.** [`CanaryHook._doIntent`](../../../canary/src/CanaryHook.sol#L500) calls `manager.swap` at line 508. In supplied [`Hooks.beforeSwap`](../../../canary/lib/v4-core/src/libraries/Hooks.sol#L248), line 253, and [`Hooks.afterSwap`](../../../canary/lib/v4-core/src/libraries/Hooks.sol#L285), line 293, `msg.sender == address(self)` returns without calling the hook. The manager sees CanaryHook itself as the sender of that intent swap.

No explicit cache/capture plus `meter.record` surrounds this self-swap. `lastSwapBlock` is assigned only in CanaryHook's `afterSwap` at line 180. Consequently a successful fee-producing intent swap can update pool global growth while omitting bucket growth, the passage-clock observation, and the last-swap-block update. The full-range twin reads global growth while range twins read the meter, so their accounting can diverge on this path. A later ordinary swap starts a fresh cache and does not recover the missing earlier growth. The same-block deposit policy also lacks this swap's block marker; this is a policy/instrumentation gap, not a demonstrated deposit theft.

**Fix direction:** factor an internal metered-self-swap helper. Capture starting price, tick, input-side global growth, and liquidity **after all intent liquidity modifications and immediately before the swap**. After success, explicitly record the module and update `lastSwapBlock`, before subsequent scoring snapshots/settlement interactions. Capturing local values avoids relying on a shared cache for this already-known self-call path. Do not directly call the external manager-only callbacks, and do not add a second record to ordinary callback-metered router swaps.

**Needed runtime regression:** a successful signed swap intent in each direction, with nonzero fees; compare global-growth delta against whole-grid growth using the documented floor/modulus, assert the block marker, and inspect clock pending state. Include liquidity modifications followed by the swap, and confirm one—not two—records for a router swap. Existing intent tests are not this regression: the common helper sets `SwapOp.on = false`, and an explicit destructive swap leg is tested as a revert.

### F2 — Equal endpoint liquidity does not prove constant capacity liquidity

**Confirmed inference error; mode/path-dependent impact.** [`BucketFeeMeter.recordSwap:209–217`](../../../canary/src/lib/BucketFeeMeter.sol#L209) treats `oneBucket && liqStart == liqEnd` as sufficient to skip the walk with capacity enabled. Equal endpoints permit interior changes: an initialized tick can add `+L`, and a later tick subtract `-L`, inside the same meter bucket.

Illustration, not a v4 runtime reproduction: with positive equal growth weights and liquidity **100 → 200 → 100**, unscaled true capacity is `1/100 + 1/200 + 1/100 = 1/40`; the shortcut is `3/100`, 20% larger. Different interior maps can bias in the other direction. The first-order **one-bucket growth total remains correct**; it is the liquidity-normalized capacity that uses the invalid shortcut.

The supplied capacity tests use bucket width 60 and tick spacing 60. They cover constant one-bucket liquidity and a liquidity change across regions, not two offsetting interior changes in a wider bucket. CanaryHook's normal test module has capacity disabled, so this is not a claim that its current lean configuration uses the erroneous capacity value.

**Fix direction:** with capacity on, walk even a one-bucket path unless no initialized-tick/liquidity change can be proved for that actual path. A verified alignment/spacing restriction or bounded bitmap check could preserve a fast path; endpoint equality alone cannot. Add a same-bucket test with smaller tick spacing, an interior added-and-removed liquidity island, equal endpoint liquidity, and comparison against per-region growth/liquidity. Include zero-liquidity endpoints with an interior island.

### F3 — Public read ranges are not validated before raw storage reads

**Confirmed source behavior on invalid inputs.** [`CanaryMeter.sol:118–129`](../../../canary/src/CanaryMeter.sol#L118) and [`CanaryMeterHook.sol:126–140`](../../../canary/src/CanaryMeterHook.sol#L126) do not enforce `lo <= hi < n` for bucket reads, or `tickLower < tickUpper` for tick reads.

- With blocked summaries enabled, `range(n, n)` reads `base + 1 + n`, the **first block summary**, as though it were bucket `n`. It can return real growth for a nonexistent bucket.
- Larger indices can read outside the intended namespace. These are view reads, not arbitrary writes or a blockchain confidentiality break.
- Very large blocked ranges can exhaust the caller's gas. With `hi = type(uint256).max`, index increments can wrap back to zero while the inclusive loop condition remains true. No EVM/OOG reproduction was run.
- Fenwick reads lack a bound on prefix count; `hi == max` instead panics at the Solidity `hi + 1`. The internal `fenwickAdd` has a separate precondition: `bucket == max` produces `i = 0`, whose low-bit increment never progresses. **That write case is not reachable through current bounded production `bucketOf` callers.**
- Empty/reversed tick ranges can return nonempty bucket growth, modular subtraction artifacts, or a panic; `tickUpper == type(int24).min` underflows at `tickUpper - 1`.

**Fix direction:** reject invalid public ranges once with custom errors. Require `lo <= hi && hi < buckets`, and validate tick ordering before subtraction. Decide explicitly whether out-of-protocol-range ticks are rejected or intentionally mapped to edge tails. Keep internal helpers' bounded-input contracts documented and test invalid cases separately from correct-range equivalence.

This is an API integrity and gas-boundedness issue on invalid inputs, not an established vault-loss exploit: normal Canary range-twin inputs go through `aligned` and bounded bucket conversion.

### F4 — Step-cap fallback stops checking remaining liquidity

**Confirmed source/comment mismatch; triggering prevalence unmeasured.** [`MeterCore.sol:24–27`](../../../canary/src/lib/MeterCore.sol#L24) says that beyond either bound the remainder remains liquidity-checked. This is true of the **segment-cap** design, which suppresses more bucket entries while continuing the liquidity walk. It is not true of the **step-cap** branch.

At [`BucketFeeMeter.sol:326–332`](../../../canary/src/lib/BucketFeeMeter.sol#L326), exhausting the budget sets `xt = sw.sB`, accrues the entire remaining path at the cursor's current liquidity/current credited entry, then breaks. Remaining initialized ticks and holes are not checked. If current liquidity is zero, the remainder can receive no weight even when later liquidity resumes; the zero-total fallback then places exact growth in the start bucket without capacity attribution.

The bounded fallback is valuable for swap cost/liveness. It still conserves the masked growth total through splitting/fallback, but does **not** establish exact spatial/capacity attribution. The returned entry count is not an explicit quality flag. Small tick spacing, many bitmap words, or dense initialized ticks are relevant stress cases; no empirical frequency or gas bound was measured here.

**Fix direction:** correct the comments, distinguish `segmentCapped` and `stepCapped`, and decide how a range-twin/scoring consumer should handle uncertain attribution. Options include a quality flag or separately accounted unattributed tail; do not silently represent a capped replay as exact, and do not remove the work cap without gas evidence. Add forced-low-limit helper tests and a production-limit stress case that crosses liquidity changes/holes after the cap.

“Never reverts” should also be scoped to valid input/trusted manager and sufficient gas. External reads, dependency failures, checked arithmetic preconditions, and EVM resource exhaustion still exist.

### F5 — Transient cache ownership is correct, but overlap protection is implicit

**Conditional composition concern, not a demonstrated current exploit.** EIP-1153 state is transaction-scoped **and contract-owned**, not local to a Solidity function, pool, callback frame, or unlock.

- Internal library execution uses the host's transient storage.
- A normal `CALL` to CanaryMeter uses the module's different transient owner. CanaryHook correctly consumes its own cache and passes starting values to `record`; the module correctly uses `finishFrom`, not an attempt to read the hook's cache.
- `DELEGATECALL` would instead share the caller's owner/layout; this must be reconsidered before any proxy/plugin migration.
- Successful callback writes remain available to a later callback in the transaction. Reverting a frame rolls back transient writes in its subtree; end-of-transaction clearing is not the only cleanup mechanism.

`takeSwapStart` reads then **zeros all three cache slots** before the external module/oracle work. This supports sequential swaps in one transaction and avoids consuming stale growth/liquidity after a successful take.

The cache is nevertheless one **unkeyed global frame per host address**. A new start can overwrite an outstanding start; afterSwap carries no pool identifier/depth to detect a mismatch. Pool keying alone would not solve nested swaps of the same pool.

Current code substantially limits reachability: beforeSwap performs only static manager reads and returns zero deltas, the supplied manager then performs its internal swap, and afterSwap consumes the cache before additional work. No current overlapping-frame exploit was established. v4's unlock prevents nested `unlock`, but should not be described as a blanket ban on all manager operations while unlocked.

`TransientSlots.enter/exit` and accumulator helpers are only used by the test harness in the inspected own production corpus. **CanaryHook's actual guard is the persistent `_l` lock modifier at line 140**, not this transient lock. Merely having a transient guard library does not mean the swap cache or vault is protected by it.

**Fix direction:** write down “one outstanding start per host address” as an integration contract, preserve clear-before-external-work, and add transaction-boundary, caught-revert, multi-pool sequential, and intentionally overlapping-frame tests. If future callbacks do external mutable work, deliberately choose a begin/end guard or pool-plus-depth stack. Do not casually put the vault's ordinary lock on both callbacks: manager callbacks must still work during guarded vault actions. Any persistent-to-transient guard migration must preserve normal release, revert behavior, callback readability, and the 0.8.26 compilation path.

### F6 — Supplied manager return lengths are an important dependency invariant

**Conditional incompatible-manager concern, not a supplied-PoolManager vulnerability.** [`StateLibrary`](../../../canary/lib/v4-core/src/libraries/StateLibrary.sol) requests 2/3-word arrays and uses `mload(data + 32/64/96)` without checking the returned array length (`getFeeGrowthGlobals`, `getTickInfo`, tick outside growth, and position reads).

The inspected [`Extsload`](../../../canary/lib/v4-core/src/Extsload.sol#L18) returns the requested word count for these fixed small requests. Under that manager implementation, the accesses have the expected data. The immutable manager and checked callback ordering are helpful trust boundaries.

A different manager can, however, return a **shorter but ABI-valid `bytes32[]`**. Solidity's ABI decoder checks the encoded array it receives, not that the array length equals the requested slot count. The assembly loads would then access outside that returned array and obtain unintended memory words instead of an explicit bounds failure. This concern is distinct from malformed ABI that the decoder already rejects.

**Follow-up:** pin/verifiably identify the manager implementation and dependency layout; at any compatibility boundary, prefer exact-length checks or ordinary indexed reads before trusting those words. No dependency fork/edit is proposed without authorization. Add a deliberately short-return mock only if generalized manager support is intended.

## 5. Plain Solidity alternatives: use selectively, not ideologically

The existing references are useful and should be preserved:

| Implementation | Useful comparison | Limits |
| --- | --- | --- |
| [`BucketFeeMeterPlain`](../../../canary/src/research/BucketFeeMeterPlain.sol) | A mapping of compiler-packed `uint128 g0/g1` with unchecked lane arithmetic, and a Solidity range loop/replay. | Lean blocked-only: no Fenwick, block sums, or capacity. Mapping hashing/storage layout differs from adjacent raw slots. |
| [`CanaryMeterHookPlain`](../../../canary/src/research/CanaryMeterHookPlain.sol) | Compiler-managed packed clock, named transient cache or persistent-cache baseline, same readout ABI for lean tests. | Does not mirror production constructor validation; transient variables require Solidity 0.8.28+; this file is 0.8.38. |
| [`ClockRef` in Meter.t.sol](../../../canary/test/Meter.t.sol#L87) | Clear expression of block-persistence/hysteresis semantics. | Ordinary checked arithmetic, uint256 block field, and zero-h division are not identical to every assembly boundary/wrap case. |

`MeterHookPlainTransientTest` and `MeterHookPlainStorageTest` inherit the lean meter tests in the existing test source. That is an appropriate reference structure, **not evidence those tests were run by this reviewer**.

Important equivalence limits: the production clock's `sqrtSum` wraps while the plain hook's `sqrtSums` addition is checked; ClockRef's counters are checked; the plain constructor lacks production parameter guards; and plain helper zero-limit behavior is not identical to the production helper's normalization. Specify intended inputs and modular semantics before calling either an all-input oracle.

Reasonable simplification candidates:

- Keep raw `sload/sstore` or `tload/tstore` at a small, documented boundary, while evaluating pure packing/unpacking/control logic in typed Solidity under identical semantics.
- Use named transient state variables for **new 0.8.28+ hosts** if readability outweighs packing/codegen differences. Do not move this syntax into a hook still compiled with 0.8.26 without a migration plan; the raw helper deliberately supports 0.8.24+.
- Keep the two-word scratch hash helpers unless an equal-semantics measurement shows the higher-level alternative is worthwhile. Their memory contract is particularly simple.
- Do not follow `asm-keccak256` by hand-encoding EIP-712 blindly: type widths, byte ordering, padding, and domain semantics matter more than an unmeasured gas suggestion.
- Preserve lane masking, signed extraction, clear-before-external-work, bounded replay, the head-loop Boolean fix, and skipped clock writes in any rewrite.

Use identical successful swaps, liquidity maps, rounding/modulus, compiler/EVM/profile, and cold/warm transaction conditions for the coordinating researcher's gas comparison. A lean mapping-vs-adjacent-slot comparison mixes layout and codegen effects; a transient-vs-persistent cache comparison additionally measures EIP-1153, not just assembly.

## 6. Handoff: what remains to validate

This review ran **no full Forge builds/tests**, formatter rewrites, deployment, fork transaction, gas experiment, or `--decode-internal` trace. Those experiments belong to the other researcher. Suggested runtime priorities are:

1. Successful hook self-swaps versus ordinary router swaps, including after-modification start capture and block-marker/clock assertions.
2. Capacity with equal endpoint liquidity but interior changes in a wider-than-spacing bucket.
3. Invalid public bounds and uint256/int24 extremes; maintain correct-range lane/layout differential tests.
4. Separate segment- and step-cap cases, including liquidity holes/resumption beyond the cap and total-growth conservation.
5. Same-transaction sequential swaps, overlapping-frame harnesses, cross-address ownership, caught reverts, and transaction-end clearing. Add user/config-bit and counter-wrap tests when extending the plain oracle.

For the tooling pipeline, pin a tested Forge/Solar combination, retain the compile-group/config record, make the own libraries visible to source control, and adopt a warning-deny policy only after justified suppressions and real findings are baselined. Solar lint is helpful feedback, **not the acceptance criterion for assembly correctness**.

### Evidence index and primary references

- [Solar-backed source lint](assembly_solar/forge_lint_canary_src.txt), [test-source lint](assembly_solar/forge_lint_canary_test.txt), [library lint](assembly_solar/forge_lint_assembly_libraries.txt).
- [Tool versions](assembly_solar/tool_versions.txt), [SVM compiler inventory](assembly_solar/macos_solc_versions.txt), [Canary config](assembly_solar/canary_config.json), [root config](assembly_solar/root_config.json).
- [Namespace/selector checks](assembly_solar/namespace_and_error_checks.txt), [artifact bytecode audit](assembly_solar/lint_artifact_audit.txt), [mathematical/source-hash verification](assembly_solar/static_review_checks.txt).
- [Exact-commit Foundry lint integration](https://github.com/foundry-rs/foundry/blob/b0a9dd9ceda36f63e2326ce530c10e6916f4b8a2/crates/forge/src/cmd/lint.rs) and [Solar pinned README](https://github.com/paradigmxyz/solar/blob/1f2806951b5c6a166edd975ebd797a3ebd5ff9f1/README.md); local copies and fetch records are retained above.
- [EIP-1153](https://eips.ethereum.org/EIPS/eip-1153): contract ownership, transaction lifetime, revert semantics, and transient opcodes.
- [Solidity inline assembly documentation](https://docs.soliditylang.org/en/latest/assembly.html): narrow-value cleanup and the memory-safe annotation contract.

All recommendations are proposals for subsequent authorized implementation; this review changed no production mechanism.
