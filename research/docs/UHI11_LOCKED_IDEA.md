# UHI11 locked idea: Leash (working name), value-bounded curated liquidity

Date: 2026-11-16. Status: locked as the project idea. Tags: [V] verified in a source this session, [D] derived/checked by me, [U] unverified.

## One sentence
A curator can do anything to the vault's Uniswap v4 liquidity as long as the vault's value at the oracle price does not drop; the hook checks this at the end of every action, charges any excess to the curator's bond, and lets depositors exit in kind at any time.

## Why this (against the guide and the rubric)
- Guide: white space 01 signed intents, 02 bounded permissions, 04 migration; HWM fee; exit-protected following; win condition "automation + accountability + exit rights"; problem 02 (ALMs wrap from outside), 04 (rebalances front-run), 05 (curator economics have no shared standard). No auctions.
- Directory check (759 rows, keyword) [V]: zero hits for "high-water", "performance fee", "exit right", "mandate", "loss limit", "drawdown", "strategy vault", "signed intent". Steakhouse, Gauntlet, Arrakis, Bunni, Charm integrations: 0. Morpho appears 6 times, all as a lending yield venue (UniCord, Hedgehog ALM, SYHook, FxHedgeHook, FeeCompounder, Liquidity Firewall).
- Rubric: Original Idea 30%, Unique Execution 25% (architecture, integrations), Impact 20%, Functionality 15%, Pitch 10%. Tests OR frontend required; plan both.

## Core maths [D]
- Position claim value at reference price R: V_R = L [ (1/s - 1/s_b) R + (s - s_a) ], s = clip(sqrt(R), s_a, s_b), token1 units. CORRECTED 2026-11-16: the earlier form L(2s - s_a - s^2/s_b) is right in range and above range but overvalues a position below range (4.96 vs 3.67 at R=2000 for range 2700-3300); earlier checks were all in range.
- NAV_R = sum V_R(positions) + R*idle0 + idle1 + value of yield-venue claims.
- Leak(action) = max(0, NAV_R(before) - NAV_R(after)), measured over the whole unlock, independent of pool spot.
- Check run: vault 10 ETH + 30,000 USDC, R = 3000, re-mint range [2700, 3300] at spot 3000 / 3030 / 3150 / 3297 -> leak 0 / 2.2 / 39.2 / 111.6 bp. Same range and tick shift, so tick-shift limits do not bound loss; value limits do.
- Inventory-preserving re-range: 1/s_b = 1/s - x (s - s_a)/y keeps holdings fixed (verified numerically); only inventory changes need a swap.
- Oracle tolerance: allowance += |exposure change| * sigma_ref * sqrt(lag).
- Yield parking rule: park only if r * T_out > c_move + expected leak.

## Mechanism
1. Roles mapped from Morpho Vault V2 (Owner, Curator, Allocator, Sentinel; timelocked changes) [V roles from Morpho docs and Steakhouse]. Owner sets hard limits behind a timelock; Curator signs EIP-712 intents inside them; anyone may execute (allocator); Sentinel can only freeze or de-risk, never block exit.
2. Shares priced at NAV_R, not spot; deposits/withdrawals revert if |spot - R| > delta.
3. Intent = target ranges/composition + max leak + expiry + nonce + pool. Hook executes in one unlock, checks leak <= remaining epoch allowance at the end (not per swap), else reverts.
4. Leak ledger per curator per epoch (deterministic cost of management in bp); excess leak paid from curator bond; bond exhausted freezes curator.
5. HWM performance fee on NAV_R with streaming clawback; strategy version migration through timelock and opt-out window; in-kind exit always.
6. Yield module: idle capital parked into an allowlisted ERC-4626 vault (target: a Steakhouse-curated Morpho Vault V2 USDC vault on Base, which exists [V Steakhouse update Aug 2026]); claim valued at convertToAssets with an independent bound and per-venue cap. Unichain deployment of those vaults not confirmed [U].

## Mechanism stack v2 (added 2026-11-16)
Core (build first): M1 value invariant (above), M2, M3, M4, M6, M8, M10, M12. Stretch: M5, M7, M9, M11.
- M2 Mode machine. Normal / Degraded / Frozen. Inputs: oracle age, two-source disagreement, |spot - R|, venue anomaly flag. Degraded allows only inventory-preserving or de-risking intents and exits; Frozen allows exits only. (Assay halt detector; Lachesis stalePolicy.)
- M3 Leaky-bucket allowance. Capacity C, refill rho per block, so loss in any window T <= C + rho*T. One number for depositors and auditors.
- M4 AIMD capacity. Curator AUM cap += a per clean epoch (zero excess leak and NAV_R above hurdle), cap *= 1/2 on breach, 0 on freeze. A new curator can lose at most cap_0 x allowance. Integrity-gated "performance-gated capacity", deterministic, no statistics.
- M5 Best-execution split. Leak = baseline (<= fee*|delta| + oracle tolerance, free) + excess (billed to bond). Stops extraction hidden inside normal rebalancing cost.
- M6 Netted zaps at reference price. Opposite single-sided deposits/withdrawals in an epoch settle at R with fee f to LPs; only the residual touches the pool. Fair when the residual is under half the gross (Walras-style). Risk: stale R lets one side extract from the other, so net only when |spot - R| <= delta and cap the size. (Workshops 6 and 10; Walras.)
- M7 Classes and mirrored followers. Risk-tier classes (own allowance, width bounds, venue allowlist), each a salted sub-account. A lead intent is mirrored across follower classes in one unlock; a class whose bounds would be breached is skipped, not reverted. Keeps gas O(classes), not O(followers).
- M8 Dead-man switch and living will. Curator pre-signs a fallback intent. After T_stale without a heartbeat, or an oracle outage past T_o, anyone may execute it inside the invariant; if that is impossible, in-kind exit opens. (Guide: exit-protected following.)
- M9 Yield-venue firewall. Venue claim valued as shares*rate*(1-h(u)), h rising with utilisation; convertToAssets must be non-decreasing except dips <= eps, else recall and halt; per-venue cap; recall buffer sized for the largest single rebalance.
- M10 HWM fee. Dilution crystallisation at epoch end, per-depositor equalisation so late depositors do not overpay, fee on NAV_R net of excess leak, streamed with clawback. Version migration only through timelock and opt-out.
- M11 Policy modules (modl-style). Each rule is a module check(before, after); Owner adds modules behind the timelock; curators cannot remove them.
- M12 Action receipts. One standard event per action: curator, leak, baseline, excess, NAV_R before/after, mode. This is the deterministic track record and the leaderboard source.

## Concentrated-liquidity integrations (researched 2026-11-16)
Verified from Arrakis's public docs repo (ArrakisFinance/arrakis-docs, cloned and read) [V]:
- Arrakis Modular is deployed on Ethereum, Base, Arbitrum, BNB, Plasma, Optimism, Polygon, Ink, Unichain and Sepolia with shared CREATE3 addresses; ArrakisStandardManager 0x2e6E879648293e939aA68bA4c6c129A1Be733bDA; a Uniswap V4 Private Module beacon exists on each, including Base, Unichain and Sepolia.
- VaultInfo = {lastRebalance, cooldownPeriod, oracle (IOracleWrapper: getPrice0/getPrice1), maxDeviation, executor, stratAnnouncer, maxSlippagePIPS, managerFeePIPS}. The vault owner sets `executor`; the executor calls ArrakisStandardManager.rebalance(vault, payloads[]).
- The manager already values the vault before and after a rebalance as amount0*price0 + amount1 against the oracle (slippage check) and calls module.validateRebalance(oracle, maxDeviation). Private vaults are owned by the NFT holder with no timelock; public vaults sit behind a multi-day DAO timelock.
Integration design: LeashExecutor is registered as `executor` of an Arrakis private vault. It verifies the curator's EIP-712 intent, calls rebalance, then checks V_R and the mode machine, bills excess leak to the bond, writes the receipt. Arrakis's own checks still apply (belt and braces). Leash reads R from the vault's IOracleWrapper plus a second source. Native mode (pure v4 hook) serves pools without Arrakis. Reading the per-range liquidity of the module's positions through PoolManager/StateLibrary is assumed, not yet checked [U].
Correction to the novelty claim: an oracle-valued before/after check already exists in Arrakis (and in Aera). Leash's delta: claim-valued V_R (Arrakis's amount0/amount1 are holdings at current price, which stay conserved when a position is minted at a distorted spot; this is my inference from the docs, not tested [D]), bond-backed authority, integrity-gated capacity, receipts, safe mode, fee standard, exits.
Not verified: Gamma v4 LP vaults (self-described, no docs found), Steer Liquidity Hooks for v4 (self-described), Charm v4 (Medallion, unverified aggregator source), Revert v4 auto-range, Kodiak. Bunni v2 shut down in Oct 2025 and relicensed to MIT: code reuse is possible, an integration is not.

## Prior art and honesty
- Aera has a configurable maximum-loss guardian parameter and had a Cantina finding where a swap-path miscalculation bypassed the daily loss limit [V, search summary only]. Our contributions: LP-position-aware V_R, the whole-unlock end check (avoids per-swap bypass), v4-native enforcement, role mapping, ledger.
- Bunni (Sep 2025, about $8.4M): flash-loan price manipulation, rounding direction in idle-balance updates, 44 small withdrawals [V]. The |spot - R| guard and NAV_R share pricing are designed to trip on this; not tested [U]. Gamma Jan 2024 share-pricing root cause not confirmed this session [U].
- Not claimed: strategy alpha. This bounds what actions cost, it does not prove a curator is good.
- Known limits: oracle dependence (staleness halt, two-source median, deviation cap), liveness griefing by distorting spot, fast-market false leaks, ERC-4626 share-price inflation on the yield venue.

## Evidence plan (winner-style)
1. Differential test: Solidity V_R vs Python reference; fuzz invariant "NAV_R after >= NAV_R before - allowance" over random actions.
2. Exploit suite: sandwiched rebalance, manipulated-spot mint/burn, nested swap, donate, stale/forged oracle, 4626 donation inflation, rounding-direction (Bunni-style) withdrawals.
3. Real-data replay: cost distribution of naive curator rebalances on a real pool path, with and without a simulated sandwich.
4. Publish limits and any null results.
5. Example: same rebalance on an unprotected vault loses tens of bp when sandwiched; Leash reverts.
