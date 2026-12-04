# Isolated v4 state-read batching experiment

As of 2026-11-19. Research only; no Canary or v4 sources are modified. Run `python3 run_experiments.py` from this directory. It also derives the analysis; `python3 analyze_results.py` can regenerate that analysis without rerunning Forge.

All artifacts, cache, gas snapshots, generated manifests, and logs stay in this isolated project. Imports resolve read-only to the existing Canary dependencies. An already installed local solc 0.8.26 is used offline, with Cancun, via IR, optimization, and explicit `--isolate`. Runs 200 and 44,444,444 represent Canary's deploy and runtime optimizer settings; this does not claim the whole CanaryMeter (pragma ^0.8.38) was compiled with 0.8.26.

## Matched semantics

1. **Swap-start retrieval:** the actual `CanaryHook.beforeSwap` / `MeterCore.start` helper sequence (slot0, both fee globals, liquidity) versus one contiguous four-word read, one sparse three-word read, and three single-word calls selecting only the input-side growth. All use identical Canary `TransientSlots` cache/take/clear calls. Tests fuzz full-width prices, signed ticks, dirty neighboring protocol/LP-fee bits, both directions, growth, and liquidity. Each `run` asserts a second cache take is empty.
2. **Inside-fee retrieval:** actual `StateLibrary.getFeeGrowthInside` per range versus shared global/tick snapshot and one sparse read over all core/boundary words. Q128 wrapping math and `[lo, hi)` tick branches are identical. No deduplication is added: adjacent ranges may load the same boundary twice. N=1,4,24; 24 reflects the source maximum of four sleeves × six positions, not a measured live portfolio distribution.

The seeded contract inherits the unmodified official `Extsload`. It is not a full PoolManager: tests show read/formula parity given layout-compatible stored words, NOT accurate swap attribution, probe lifecycle safety, real swaps, or production gas savings. Arbitrary fee words include wrap cases and need not correspond to a feasible trading history.

## Gas scope

`snapshotGasLastCall` is collected immediately after the non-view outer `run` call, with `--isolate`. It is transaction-like gas for that measured call, including intrinsic/calldata costs and nested calls, not gas of the whole test function. Warm-up, when requested, occurs within `run`, identically across alternatives, and is **included** in reported gas. For warmed comparisons, compare differences, not warm-row absolute numbers against cold-row numbers. The ten-start case reads unchanged state ten times within one transaction: it exercises transient consumption and warming, not ten executed pool swaps.

See `logs/forge-version.log`, `logs/solc-version.log`, `logs/config-*.log`, `logs/tests-*.log`, `logs/trace-*.log`, and `results/snapshots-*/`. Config logs redact inherited credentials. `results/manifest.json` fingerprints inspected original sources before/after, all compiled source inputs, experiment sources, and the compiler binary. `results/analysis.json` and `results/read_deltas.md` derive deltas and isolated reader bytecode sizes from saved output. Analysis also checks compiler settings in each saved reader artifact, verifies the external read-call topology, and matches measured external-frame gas to saved snapshots. It identifies measured calls by their immediately following snapshot cheatcode, excluding subsequent parity-oracle calls. Optimized internal-frame argument decoding is not treated as reliable correctness evidence. Source and experiment conclusions appear in the parent research note.
