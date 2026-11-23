# Architecture and build order

Module to spec item:

| Module | Spec item | State |
|---|---|---|
| `src/lib/Wealth.sol` clipped, capital-coupled wealth step | 2 | done, tested |
| `src/interfaces/IRefOracle.sol` swappable reference feed | 5 | interface only |
| `src/CanaryHook.sol` hook skeleton | all | stubs |
| `src/lib/Score.sol` hedged return, excess, executed fraction c_t | 2 | done, tested (differential check vs floorcheck.py still to do) |
| incumbent stress cap, passive reserve, deleverage | 1 | not started |
| fee escrow, vesting, clawback | 3 | not started |
| mode machine with TWAP check (tau 200 bp, D 1 h, MAX_AGE 2 h) | 5 | not started |
| `poke()` reward and fee-budget gate | 6 | not started |
| incumbent bond at `promote()`; small fixed candidate bond | 7 | not started |
| per-class parameter presets | 8 | not started |

Order of work follows the contract change list at the end of the spec. Each step lands with a test, and the scoring step is checked against `research/lab/real/pools/floorcheck.py`.

Reference prototype (not for reuse as is): `research/prototype/`.
