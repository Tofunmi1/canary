# Canary: a learning path to understand everything we have built (2026-11-18)

Goal: you and I use the same words and the same mental model, so your inputs land on the right lever. Read in order; each layer
needs only the one before. Every layer says (1) what it is in plain words, (2) why Canary needs it, (3) where it is in this
repo, (4) outside material, (5) a question you should be able to answer before moving on.

Link status: **opened** = I fetched the page and confirmed what it is; **search** = surfaced in search results, not opened.

---

## 0. The whole thing in one page (read this first)

Canary is a Uniswap v4 hook that manages one pool's liquidity for depositors. Several curators (strategies) can run at once, each
in its own **sleeve** (an isolated slice of the pool's liquidity). A new strategy starts with **1%** of the money and earns more
only by beating two **passive twins** run in the same pool over the same period:

- **full-range twin**: a plain full-range LP position (what doing nothing smart earns);
- **range twin**: a static position at the strategy's own starting range (so "just picked a good range" earns nothing).

How a strategy is scored (everything is measured against these, never in isolation):

1. **Raw return** of a position = what it is worth now vs before, in the pool's token units. It mixes skill with just holding ETH.
2. **Hedged return** = raw return minus `delta x price move`, where delta is the position's ETH exposure. It is what you would
   earn if you hedged the market exposure continuously. It isolates *fees earned minus what arbitrageurs take (LVR) minus costs*.
3. **Excess** `x` = strategy's hedged return minus the best of its benchmarks. Positive means it beat passive.

How capital is earned (the **betting rule**): each strategy has a wealth `W`, starting at 1. Each scoring period (epoch)
`W <- min(M, W * (1 + kappa * x))`, floored at 0, and its weight in the pool is `w0 * W` (w0 = 1%). Think of it as a gambler
betting on "this strategy has real skill". If it has none, `W` cannot grow in expectation, so the chance it ever reaches the cap
`M` is at most `1/M` (M = 20 -> at most 5%). A strategy that reaches `M` and stays there long enough can be **promoted**:
it becomes the incumbent by re-keying signing authority, with a notice period so depositors can leave first (no liquidity moves).

Safety around that: a **bond** the curator posts and loses on a big loss; a permissionless **stop** that withdraws a candidate
whose running loss passes a limit; a **stress cap** on weight (so a price gap cannot cost the pool more than a budget); an
**in-kind exit** for depositors that needs no oracle; a **high-water-mark fee** paid to curators only on excess over passive.

How we **measure** (the judge): marks come from a Chainlink-style price feed (it updates on a deviation or a heartbeat); the first
swap after each new feed round "checkpoints" every sleeve (re-marks it). A **meter** module records fee growth per price bucket
by replaying each swap through the pool's tick bitmap, so range twins can be read exactly for any range.

What the research says (honestly, see section 9): winners exist in about half the 0.3% volatile pools and in stable pools, they
are pool- and regime-specific, and none exist in 0.01%/0.05% volatile pools, where we instead designed a bounded **dynamic fee**.

Vocabulary you will see everywhere:

| term | meaning |
|---|---|
| sleeve | one strategy's isolated liquidity inside the hook |
| twin | passive benchmark position in the same pool (full-range, or static at the strategy's range) |
| epoch | one scoring period (a day in the prototype); a stop closes it early for that sleeve |
| excess `x` | hedged return of the strategy minus its best benchmark |
| kappa / b | bet size / the per-epoch loss the rule assumes (b = 1/kappa) |
| M | wealth cap; also the promotion multiple (false-promotion bound 1/M) |
| checkpoint | re-marking every sleeve at the reference price |
| reference price | the feed's price, never the pool's own price (a pool price can be pushed for a block) |
| leak | value a curator action loses (checked after every action) |
| LVR | loss-versus-rebalancing: what arbitrageurs extract from an LP when the price moves |
| markout | LP's gain or loss on a trade, marked at the reference price |
| dual gate | promotion also needs raw return not far behind the full-range twin |

**Check yourself:** why do we compare to twins instead of just looking at a strategy's return? Why hedged and not raw?

---

## 1. Uniswap v3 mechanics: price, ticks, liquidity, fees

What: a pool holds liquidity in price ranges; price is stored as sqrt(P) in a 96-bit fixed-point number; ranges snap to
**ticks** (price steps of 0.01%); liquidity `L` is how much a range can absorb per sqrt-price step; fees accrue as
**fee growth per unit of liquidity**, with "outside" snapshots per tick so a range's fees can be computed by subtraction.
Why Canary needs it: the twins are read straight from fee-growth state; the meter replays swaps tick by tick; the value formula
`V_R = L[(1/s - 1/s_b)R + (s - s_a)]` is range math.

- In this repo: `learning/README.md` (start here), `learning/V3_WORKBOOK.md` chapters 01-06, `learning/CONCEPTS.md` (formula sheet),
  `LEARN.md` section 3 ("mental model in five lines") and 4, the interactive `explainer/index.html` (open in a browser: reserve
  curve, tick lattice, swap simulator, fee-growth lab). Run `python3 learning/drill.py start v3 1 1` for the first exercise.
- Outside: [Uniswap V3 Development Book](https://www.uniswapv3book.com/) (opened; build a v3 pool in Solidity milestone by
  milestone, milestones 3 and 5 cover ticks and fees).

**Check yourself:** a swap crosses an initialised tick. What changes: `L`, price, fee growth outside? Why can fees of any range
be computed from two global numbers and two tick snapshots?

## 2. Uniswap v4 mechanics: PoolManager, flash accounting, hooks, dynamic fees, transient storage

What: all pools live in one contract (PoolManager). You `unlock` it, do actions, and it tracks **deltas** (what you owe or are
owed) in transient storage, requiring them to net to zero by the end (**flash accounting**). A **hook** is a contract whose address
bits say which callbacks it gets (before/after swap, liquidity changes, donate, ...). A pool created with the **dynamic-fee flag**
can change its fee per swap through the hook; that flag is fixed at creation (the fee value is not).
Why Canary needs it: the hook is also the pool's only liquidity manager; every sleeve operation is one unlock; the checkpoint,
meter, stop and (planned) fee policy all hang off swap callbacks; transient storage (EIP-1153) carries swap-start state cheaply.

- In this repo: `learning/V4_WORKBOOK.md` (chapters 01-10: settlement, hooks, dynamic fees, returned deltas, address mining),
  `learning/v4/CURATED_RANGE_VAULT.md` (an earlier prototype of curated liquidity), `canary/src/lib/TransientSlots.sol`
  (raw tload/tstore), `research/CANARY_FEE_POLICY_DESIGN.md`.
- Outside: [Uniswap v4 docs](https://docs.uniswap.org/contracts/v4/overview) (redirects to developers.uniswap.org; opened the
  redirect, not the page body); [dynamic fees concept page](https://developers.uniswap.org/docs/protocols/v4/concepts/dynamic-fees)
  (search); [Volatility fee hook example](https://docs.uniswap.org/contracts/v4/guides/hooks/Volatility-fee-hook) (search);
  [v4-core source](https://github.com/Uniswap/v4-core) (opened: PoolManager.sol, libraries/Pool.sol, Position.sol);
  [v4-template](https://github.com/uniswapfoundation/v4-template) (opened: a hook + Foundry tests + deploy scripts);
  [OpenZeppelin Uniswap Hooks](https://docs.openzeppelin.com/uniswap-hooks) (opened: audited base hooks incl. fee tools);
  [EIP-1153 transient storage](https://eips.ethereum.org/EIPS/eip-1153) (opened).

**Check yourself:** what must be true of the deltas at the end of an unlock? Why must a hook's address have particular bits? Why
can a dynamic-fee pool start charging 0 until a fee is set?

## 3. LP economics: impermanent loss, LVR, fees, markout, hedging

What: when the price moves, an LP's position loses to arbitrageurs relative to a portfolio that rebalanced at the new price
(**loss-versus-rebalancing**, about sigma^2/8 per year for a full-range LP: from memory, check it in the paper). Fees are what the LP gets paid for that. **Hedging**
the position's ETH exposure removes the market-direction part and leaves `fees - LVR - costs`. **Markout** measures per-trade
whether the LP gained or lost against the reference price. Concentrating liquidity multiplies both fees and LVR, so it only
helps where fees beat LVR.
Why Canary needs it: this is the whole scoring story, and the reason winners exist in some pools and not others (section 9).

- In this repo: `research/CORE_PAPERS_REPORT.md` (LVR with fees, discrete blocks, LP as options), `research/CORE_MECHANISMS_REPORT.md`
  (Bunni v2, am-AMM, Angstrom, others: what they do about it), `research/CANARY_JUDGE_REPLAY.md` sections 9-10 (per-swap markout
  on real data: `lab/real/pools/flow.py`).
- Outside: [Automated Market Making and Loss-Versus-Rebalancing](https://arxiv.org/abs/2208.06046) (opened: Milionis, Moallemi,
  Roughgarden, Zhang; splits LP return into market exposure and "fees minus losses to arbitrageurs"); [Optimal Dynamic Fees in
  AMMs](https://arxiv.org/abs/2506.02869) (opened: fees linear in inventory and responsive to external price approximate the
  optimum); [Fees in AMMs: a quantitative study](https://arxiv.org/abs/2406.12417) and [A theoretical framework for dynamical
  fee choice](https://arxiv.org/abs/2404.03976) (search).

**Check yourself:** in ETH/USDC 0.05% we measured fees +2.28% and adverse selection -2.55% per dollar of in-range liquidity. Why
does that make a narrow range worse, not better? Why does a dynamic fee help passive LPs without creating strategy winners?

## 4. Capacity as a betting game: why "earn capital" is statistically safe

What: the wealth `W` is a **test martingale** (a bet that cannot grow without edge). If a strategy has no skill and its per-epoch
loss never exceeds `b`, then `W` is a nonnegative supermartingale and **Ville's inequality** gives `P(W ever reaches M) <= 1/M`.
If a loss can exceed `b` (a price gap), the bound degrades to `(1+delta)^n/M` and is often vacuous, which is why the stop and the
stress cap exist. The loss floor: lifetime scored loss <= w0/kappa plus the part of any epoch loss beyond b.
Why Canary needs it: this is the guarantee behind "bad strategies cannot take over" and the reason the bet size `kappa` limits
trust speed (days to the cap ~ 2187 / IR_year^2 at the best bet size).

- In this repo: `research/CANARY_JUDGE_REPLAY.md` **section 7.2** (the corrected theorems; includes my earlier wrong bound
  "1/M + P(gap)" and why it fails), `canary/src/CanaryMath.sol` (`betStep`), `canary/test/CanaryRepair.t.sol` (BetStepTest),
  `lab/real/pools/theory.py` (the numerical checks), `research/CANARY_MATHS.md` and `CANARY_PROOFS.md` (earlier versions: they
  predate the corrected rule, read them with 7.2 beside them).
- Outside: [Game-theoretic statistics and safe anytime-valid inference](https://arxiv.org/abs/2210.01948) (opened: Ramdas,
  Grunwald, Vovk, Shafer; test martingales viewed as betting wealth). Search terms for the pieces: "Ville's inequality", "Kelly
  criterion", "e-process".

**Check yourself:** a strategy earns tiny gains for months and loses 15% in one epoch. Which guarantee covers it, and which does
not? What does raising `kappa` do to trust speed and to the worst-case loss?

## 5. Measuring: oracles, checkpoints, and the judge

What: marking a sleeve needs the true price. The pool's own price can be pushed, so we use a **Chainlink-style feed**, which posts
a new round when the price moves by a **deviation threshold** or when a **heartbeat** passes. We checkpoint on the first swap
after each round. A finer feed measures better but costs more checkpoints (and gas).
Why Canary needs it: the judge's accuracy decides which winners we can see and how fast capital moves.

- In this repo: `research/CANARY_JUDGE_REPLAY.md` sections 1-6 (judges compared), **7.1 and 12.3** (oracle judge, resolution, trigger
  floor), `canary/src/ChainlinkRefOracle.sol`, `lab/real/pools/judge.py` (the oracle judge is `oracle_series`).
- Outside: [What is a deviation threshold](https://chain.link/article/deviation-thresholds) (search); [ETH/BTC feed
  page](https://data.chain.link/feeds/ethereum/mainnet/eth-btc) (search; shows deviation and heartbeat);
  [Chainlink changelog on lowered thresholds for Arbitrum feeds](https://dev.chain.link/changelog/lower-heartbeat-and-deviation-thresholds-on-select-arbitrum-data-feeds)
  (search; thresholds change, always check data.chain.link for the live value).

**Check yourself:** why 0.5%/1h finds 12 of 22 winners and 0.25%/1h finds 18, with zero false alarms in both? What does it mean
that the judge errs by omission?

## 6. The meter: exact fee growth per price bucket (the v3-mechanics-heavy part)

What: v4 only stores fee growth inside initialised ticks. To read the twin's fees for *any* range we keep our own fee growth per
price **bucket** and, after every swap, replay the swap through the pool's tick bitmap and `liquidityNet` to attribute the
swap's fee to the buckets it crossed. Layouts: a Fenwick tree (O(log n) range sums) or a blocked array. A **passage clock**
counts how many ticks price moved through. Islands, holes and protocol fees are exact in tests.
Why Canary needs it: range twins for arbitrary ranges, and the pool-native meter, without extra position state.

- In this repo, read in this order: `canary/src/lib/MeterCore.sol` -> `lib/BucketFeeMeter.sol` -> `lib/PassageClock.sol` ->
  `CanaryMeter.sol` and `interfaces/ICanaryMeter.sol` -> `canary/test/Meter.t.sol` (fuzz vs naive references; v4 exactness).
  `research/lab/` has the ticktime experiments; `src/research/BucketFeeMeterPlain.sol` is the plain-Solidity baseline.
- Outside: [Fenwick tree explained](https://cp-algorithms.com/data_structures/fenwick.html) (opened).

**Check yourself:** why does a swap that jumps over an empty stretch of ticks still attribute its fee exactly? What does the
meter cost per swap (about +54k gas through the hook) and where does the rest of the hook's cost come from (checkpoints)?

## 7. The hook, file by file

Read `canary/src` in this order (each file is short on purpose):
1. `CanaryMath.sol`: pure maths (value at a reference price, holdings, twin fees, `betStep`).
2. `CanaryHook.sol`: sleeves, intents, checkpoint, `_close` (scoring one epoch), `stopSleeve`, promotion, `_candW` (stress cap),
   the dual gate, exit. The comments state each rule's reason.
3. `ChainlinkRefOracle.sol`: feed -> sqrt price.
4. The meter files from section 6.
Tests are the best documentation of behaviour: `test/CanaryHook.t.sol` (scenarios: curated pool, caps, epochs and fees,
promotion, freeze and slash, stop, stress cap, dual gate), `FeeAccounting.t.sol` (fee identities against the real PoolManager),
`CanaryMath.t.sol` (300+300 vectors vs a Python reference), `ForkRealPool.t.sol` (mainnet fork; flaky on a free RPC).

Run (from `canary/`):
```
forge test --no-match-contract ForkRealPool            # all 145 local tests
forge test --match-test test_tight_candidate -vvvv     # one test with full call traces
forge test --isolate --match-test test_gas -vv         # real per-transaction gas
FOUNDRY_PROFILE=deploy forge build --sizes             # contract size vs the 24,576 B limit
```
Outside: [Foundry docs](https://getfoundry.sh/) (opened the redirect from book.getfoundry.sh).

Known sharp edges: `CanaryHook` is 16 bytes under the size limit (new features need a split); `canary/README.md` and
`UHI11_CANARY_IDEA.md` are out of date in places (see section 10).

**Check yourself:** find where the settle loop used to reset the incumbent's score before candidates compared against it, and
the test that fails without the fix.

## 8. The research lab: how to read our numbers

`research/lab/real/pools/judge.py` replays real mainnet v4 swaps (181 days, exact liquidity per swap segment, Binance 1-second
marks, real block timestamps) for a family of strategies (full twin, static, re-centre, vol, range-order re-ranging, protect,
cexprotect, trend) and prints, per pool: **truth** (hedged excess vs the twin marked continuously), **raw** (unhedged excess),
the oracle judge, and betting outcomes. Conventions: a **hedged winner** has truth APR > 0 and t >= 2; a **dual-gate winner** also
has raw >= -2% APR. `flow.py` does per-swap markout and the dynamic-fee counterfactual; `pool_scope.py` prints the scope table;
`ab.py`, `jit.py`, `feesweep.py` are the fee-policy and JIT experiments. Caveats that matter when reading: t-stats use daily
excess (autocorrelation is not corrected); one window per regime; strategies that win on one half win on the other half only
59-96% of the time, with about-zero out-of-sample return.

Outside: Atrium's [Uniswap Hook Incubator](https://www.atrium.academy/) (opened; the programme behind this project).

## 9. What we know, what we don't (status board)

| solid (tested or proven) | not solid |
|---|---|
| fee accounting equals the PoolManager's (tests incl. islands, holes, protocol fee) | winners are pool- and regime-specific; ETH/USDC 0.3% lost them when ETH rose |
| corrected theorems hold on 256/256 and 240/240 real series | 0.01%/0.05% volatile pools: no winners; fee policy gain is a first-order model |
| gas numbers (`--isolate`) | judge at 0.5%/1h recovers 12 of 22 winners (omission errors only) |
| stop, stress cap, dual gate, oracle checkpoints, Chainlink adapter: built and tested (145 tests) | 10-50 minute gap events cannot be stopped, only sized; stress budget untuned |
| the pool-scope table (section 12.1 of the replay doc) | other chains untested; mainnet checkpoint gas needs a throttle/poker; fork tests flaky |

## 10. Which of our own documents are stale

*Update 2026-11-18 (late): the four items below now carry a banner or corrected numbers (README, MATHS, PROOFS, CANARY_IDEA). Current numbers for everything in the replay doc are in `CANARY_RESEARCH_ROUND2.md`: three market windows, many-candidate false promotion, fee-budget gate, `poke()`, feed table, stop and stress gap, and the hedged-versus-raw finding. The "rank agreement" and "12 of 22 winners" claims below are replaced by 71 of 109 over three windows.*

- `UHI11_CANARY_IDEA.md`: step 4 says additive-increase/multiplicative-decrease capacity; the code now uses the betting rule
  (section 4 above). Its "Real-data update" says no strategy beat the twin: superseded by `CANARY_JUDGE_REPLAY.md` sections 4 and
  11-12 (winners in some pools). Leave its form text as it is.
- `canary/README.md`: lists old hook flags, "8 scenario tests", size 22,520 B. Current: 145 tests, size margin 16 B.
- `research/CANARY_MATHS.md`, `CANARY_PROOFS.md`: use the clipped rule; section 7.2 of the replay doc shows the clip is invalid
  for skewed returns. Read for the framing, trust 7.2 for the theorems.
- The earlier "rank agreement 0.97" for the oracle judge pooled stable pools in; for the volatile 0.3% pools it is 0.80-0.94
  (section 12.3).

## 11. Where your input matters, and what to read for each

| decision | read first | what a useful input looks like |
|---|---|---|
| pool scope (which pools) | sections 3, 9; replay doc 12.1 | "include/exclude pool X because ...", or which pair matters to depositors |
| fee policy in v1 | sections 2, 3; `CANARY_FEE_POLICY_DESIGN.md` | tolerance for charging retail by mistake (2.6-5.8% of volume); who may propose parameters |
| judge resolution | section 5; replay doc 12.3 | how much gas per day the pool should spend on checkpoints, and who pays |
| win definition | replay doc 7.3 and 8.1 | whether depositors care about hedged skill, raw return, or both |
| stress budget / gap size | section 4; replay doc 8.2 | how much of the pool you accept losing in a 20% price gap |
| stop level | replay doc 7.1, 12.1 | trade-off: the stop halves ETH/USDC winners (8 -> 4) but bounds epoch loss |

## 12. A five-session plan

1. Section 0 + `explainer/index.html` + v3 workbook chapters 1-2 (price, ranges). Do two drill exercises.
2. v3 chapters 3-6 (swap steps, fees) and the v3 book milestones 3 and 5; then v4 workbook chapters 1-3.
3. LVR paper (abstract, section on the main decomposition) + `flow.py` output on one pool; section 9 of the replay doc.
4. Betting-wealth maths: replay doc 7.2, then `CanaryMath.betStep` and `BetStepTest`; skim the Ramdas paper's intro.
5. Read `CanaryHook.sol` top to bottom with `test/CanaryHook.t.sol` open; run one test with `-vvvv`; then section 11's table.

After each session, tell me one thing that did not make sense; that is the most useful input I can get.
