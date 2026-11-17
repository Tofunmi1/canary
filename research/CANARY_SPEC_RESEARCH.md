# Canary spec research (2026-11-17)

Method: web searches plus page fetches, per spec. Labels: [V] read on a source page, [S] search summary only (not opened), [M] from memory, unverified. Absence in search is not proof of absence.

## 1. Closest prior art (changes our novelty claim)

**AgentFloat hook** [V, github.com/ronkenx9/agentfloat-hook]. Built for "Hook the Future" (OKX x Uniswap x Flap), May 22-28 2026, X Layer.
- Parks idle LP capital in yield (Aave V3 USDT) and recalls it just in time for swaps.
- An off-chain AI proposes yield strategies. A shadow strategy is scored against the active one. `consecutiveWins[strategyId]` lives on the vault, a loss resets it, and anyone can call `promote()` once it has won N epochs (N not stated).
- Promotion "migrates the pool's capital", so it looks all-or-nothing, not graded.
- Scoring formula is not in the README. Status is inconsistent: README says X Layer mainnet; the repo blurb and the Vercel page say testnet with 0 promotions. Settlement V2 is "audit-pending, not deployed".
- **Consequence:** we can NOT claim "first on-chain performance-gated strategy promotion". What still differs, as far as I can see: graded capacity (a sleeve earns a share, not a switch), isolated sleeves, passive twins read from v4 fee-growth state, delta-adjusted score, bond/slash, fee on excess only, authority re-keying, in-kind exit. Verify against their code before claiming.

**Vault-rehypothecation hooks** (all [V] unless noted): Bunni v2 (LDFs plus ERC-4626 reserves, now shut down), Alphix Unified Yield (hook shares appreciate with yield, JIT liquidity via flash accounting), Uniswap Labs plus Spark DualPool (live 22 Jul 2026 [V blog, S docs]: idle stablecoins in ERC-4626 vaults, deployed JIT in beforeSwap, removed in afterSwap).
- **Consequence:** venue support is well-trodden. It is not our differentiator and carries known risk. Our angle is only that venue risk is confined to a capped sleeve.

**Morpho Vault V2** [S, docs mirrors]: roles Owner/Curator/Allocator/Sentinel; adapters implement `allocate` (returns risk ids and delta) and `realAssets()`; each id has an absolute and a relative cap; caps gate allocations and are not a continuous ceiling; sentinel can revoke pending actions, deallocate, and lower caps, but cannot raise caps, add adapters, change fees/roles/timelocks; performance fee cap 50% of interest, management fee cap 5%/yr. Official docs/contracts should be read before copying exact structs.

**Arrakis Modular** [S]: oracle is "a third-party check on executor management calls", price read before and after rebalance, `maxDeviation`, `cooldownPeriod`, `executor` fields; module-level `validateRebalance`. Also a separate Price Convergence hook that moves the pool price to a reference price. Confirms our before/after check is not new.

**Not found / not checked:** Mellow (Core Vaults: per-vault limits, whitelists, verifiers, no curator custody [S]), Sommelier, Enzyme (anyone can create a vault and run any strategy [S]), Gamma, Steer, Charm, Aera. UHI9/UHI10 winner lists could not be retrieved by search; the earlier Hindsight claim came from my previous research and is not re-verified here.

## 2. Spec-by-spec findings and decisions

### Venue adapters
- Interface to copy: Morpho-style `realAssets()`, `allocate/deallocate`, risk ids, absolute plus relative caps, sentinel that can only reduce risk.
- Bunni exploit (Sept 2025, about $8.4M) [V BlockSec]: three balances (raw in PoolManager, reserves in ERC-4626, idleBalance). `withdraw()` scaled idleBalance with floor rounding while `queryLDF()` rounded up and used min() across tokens, so when one token's available balance was 28 wei the fixed rounding error was huge relative to it; 44 small withdrawals cut liquidity by about 84%. Failed invariants: withdrawals reduce available balance proportionally; liquidity not undervalued vs reserves.
  - Lessons for us: one rounding policy across modules; after every withdraw check per-token balance change vs share fraction; floors on supply/balances (dead shares); our end-of-unlock value check is the same idea at the whole-action level and should cover venue balances; extreme-price circuit breaker (tick moved 5,000 to 839,189 in one swap).
- DualPool security [S]: each vault gets a standing max token allowance, so a malicious vault can pull the hook's whole balance; emergency function pauses and zeroes allowances. Lesson: exact per-action allowances, whitelisted vaults only, reset to zero after use.
- ERC-4626 manipulation [S]: donation/inflation attacks; mitigations are virtual shares/offset (OpenZeppelin), internal accounting instead of `balanceOf`, dead shares, zero-share revert. Offsets make attacks unprofitable, not impossible. A min-shares check can itself cause DoS (Ethena finding). Not found: guidance on using `convertToAssets` as a price source, so value venue holdings at `min(previewRedeem, convertToAssets)` and cap by `maxWithdraw`; needs own test.
- Lending exit risk [S]: Aave withdrawals can fail or pay partially at 100% utilization. Exit must hand out venue shares in kind, never force a redeem; value venue holdings at what is redeemable.
- **Decision proposed:** if venues are added, one ERC-4626 adapter interface, whitelisted vaults, caps per venue, exact allowances, valuation at redeemable amount, idle-asset twin in the benchmark.

### Roles, fees, promotion
- Morpho norms: fee caps (50% performance, 5% management), timelocked parameter changes, sentinel reduce-only. Our phi must have an in-contract cap; our freeze/forceDeleverage plays the sentinel part and should stay reduce-only. Notice period for promotion matches the timelock norm.

### Reference oracle
- No source found for a hook that takes a median of Chainlink and a TWAP with staleness cutoff; it must be our own design and audited separately. Uniswap docs say custom hooks add oracle risk [S]. Uniswap's truncated-oracle hook caps recorded tick movement per block (9,116) [S, still marked in development in the 2023 post]. Chainlink primary plus TWAP sanity check is the lending-protocol norm [S].
- Mode machine (Normal/Degraded/Frozen) stays; exit never reads the oracle (already built and tested).

### Scoring maths citations
- Test martingales, e-values, betting wealth: Ramdas, Grunwald, Vovk, Shafer, "Game-Theoretic Statistics and Safe Anytime-Valid Inference", arXiv 2210.01948 [V search]. The earlier note cited arXiv 2406.15867; that was not re-checked and should be replaced or confirmed before it goes in a README.
- LVR: Milionis, Moallemi, Roughgarden, Zhang, arXiv 2208.06046 (v5, May 2024) [V search]; LVR depends on price variance and marginal liquidity. The sigma^2/8 constant for constant product is NOT confirmed by this search; read the paper's section before quoting it.

## 3. What this changes in the plan
1. Narrow the novelty claim (done in UHI11_CANARY_IDEA.md): drop "on-chain capacity from performance is new"; keep graded capacity from a paired comparison with twins from fee-growth state, isolation, and re-keying.
2. Treat venues as optional and later: they are well-trodden, risky (Bunni, DualPool allowance), and not what wins.
3. Read AgentFloat's contracts and scoring before final claims.
4. Replace/confirm the e-process arXiv id; confirm the LVR constant.

## 3b. Round 2 (2026-11-17, deeper reads)

**AgentFloat repo structure [V, GitHub page]:** `contracts/src/` has `AgentFloatHook.sol` (live), `AgentFloatHookV2.sol` (settlement, audit-pending, not deployed), `FloatVault.sol` (strategy registry, `consecutiveWins`, `promote()`), `strategies/` (`IStrategy`, `IdleStrategy`, `AaveStrategy`, `MockYieldStrategy`), Flap tax-vault files; 13 Forge tests; an `agent/` TypeScript off-chain agent and a `web/` dashboard.
- Key fact: **scoring is owner-gated.** The vault uses "Owner-gated strategy registration + score posting via OpenZeppelin Ownable"; the off-chain Scorer posts scores; promotion is permissionless but scoring is trusted ("promotion is not promoter-gated, scoring is"). Scoring formula file (`wiki/agentfloat-scoring.md`) could not be fetched.
- So our real, defensible difference: **scores are computed on-chain from v4 fee-growth state and a reference price, not posted by a trusted account**, plus graded capacity, isolated sleeves, twins, bond/slash, fee on excess only. Strategies there are also Solidity contracts (`IStrategy`), which matches our option of shipping strategies as contracts.
- Status stays self-reported (README says mainnet, repo blurb and Vercel page say testnet).

**LVR constant [V]:** arXiv 2208.06046 v6, Section 6 Example 3, eq. (19): for constant product, LVR per unit time as a fraction of pool value is sigma^2/8. Also: on the Uniswap v2 ETH-USDC pool over 99.991% of LP return variance comes from beta exposure to market risk (supports delta-adjusted scoring).

**E-process citations [V]:** canonical reference is Ramdas, Grunwald, Vovk, Shafer, arXiv 2210.01948. The earlier id 2406.15867 is Cook and Flaherty, "Hedging in Sequential Experiments" (test martingale wealth process): real, related, but secondary; cite 2210.01948 first.

**Morpho Vault V2 [V, repo README]:** adapters hold positions and report value including interest and losses; id-based risk caps (absolute and relative; relative caps are checked only on allocations, so withdrawals can push a position above them); most curator changes are submit-then-anyone-executes after a timelock, but `decreaseAbsoluteCap`/`decreaseRelativeCap` are exempt; `abdicate` permanently locks a config; an adapter registry can restrict adapters; `forceDeallocate` moves assets back to idle so depositors can exit at a cost (per-adapter penalty up to 2%); `maxRate` caps how fast the share price can rise; contracts immutable; Certora formal verification; ERC-4626 `max*` functions always return zero; fee caps 50% performance / 5% management.
- Useful for us: reduce-only fast path, abdicate for permanent trust-minimisation, `maxRate`-style cap on a sleeve's reported NAV growth per epoch (limits manipulation and fee gaming), forceDeallocate-with-penalty as the exit analogue.

**Aera v3 [S, Gauntlet docs]:** owner plus guardians; hooks are hard constraints (any hook revert reverts the whole submission); guardian actions checked against a Merkle-root whitelist. Confirms before/after checks and bounded operators are established patterns; they are not our novelty.

**Mellow Core Vaults [S]:** per-vault limits, asset whitelists, verifiers enforcing strategy permissions, FeeManager (deposit, redeem, performance, protocol fees); "dynamic rebalancing of vault allocations" listed only as a future plan.

**Gamma / Steer / Charm / Sommelier [S, weak]:** only low-authority comparison pages; a 10% protocol fee on yield for Gamma and Steer comes from one secondary source. Sommelier's strategist/cellar model not found. Treat all as unverified; read their docs directly if a comparator table is needed.

**UHI winners [V-secondary]:** from the earlier winners report: UHI10 UF-theme winners per a search summary were Hindsight, Assay, IRF, QUEUE, Walras, Lachesis, ILAL; Hindsight's repo (OoJae/hindsight-hook) was read (55,822-swap backtest, 133 tests, "we publish the null"). A fresh web search could not confirm Hindsight or the list. The report's pattern list says idle-capital-to-Aave rehypothecation is a crowded lane (only StableStream won), "AI manager" wrappers are forgettable, and no UHI1-10 directory row combined bounded curator permissions, on-chain track record, HWM fee and exit rights.

**DualPool docs:** both developers.uniswap.org pages returned 404/redirect and were not read; only the blog and search summaries support the DualPool notes above.

### Updated plan implications
1. Novelty (final wording to test): "scores computed on-chain, not posted by a trusted party", graded capacity, isolation, twins from fee-growth state.
2. Venues stay optional/late: crowded lane and the highest incident risk (Bunni).
3. Add to the build list: reduce-only sentinel path, abdication, a per-epoch cap on reported NAV growth, forceDeallocate-style penalty for in-kind exit of venue positions.
4. Maths citations are now safe: 2210.01948 and 2208.06046 (sigma^2/8, eq. 19).

## 4. Open research (not done yet)
- Morpho vault-v2 source files (exact adapter/caps structs; README read only).
- DualPool developer docs (404 on both URLs tried).
- AgentFloat contracts and scoring doc (scoring file 404).
- Sommelier, Enzyme, Gamma, Steer, Charm from their own docs.
- UHI10 winner list from Atrium/UF pages (search could not confirm).
- v4 hook address mining and flags, deployed PoolManager addresses per chain.
- Oracle design review (Chainlink feeds for chosen pair, Pyth, truncated oracle).
- Stable-pair real v4 replay (data, not web research).
