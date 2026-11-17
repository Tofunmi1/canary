# Canary: novelty write-up (items 1 and 3), integration feasibility, three-line result

Date: 2026-11-17. Labels: [V] verified in a source or run, [P] proved in research/CANARY_PROOFS.md, [N] numerically checked, [U] unverified or not built. Nothing here is built on-chain except what research/CANARY_FORK_RESULTS.md and the 27 tests already cover.

## 0. The claim, stated narrowly
Canary is a v4 hook where a strategy's capital is a function of **scores the hook computes itself from pool state**, with a **stated bound on how often a strategy with no edge can reach full capital**, and a **shared interface** for the scoring, fee and receipt layer.

Not claimed: first on-chain strategy promotion (AgentFloat has a shadow-vs-active consecutive-wins promotion; its scores are posted by an owner-gated account [V, research/CANARY_SPEC_RESEARCH.md]); first before/after value check (Arrakis, Aera); capacity from performance in general (Yearn, Morpho); benchmark-relative fees in general (Derive, Smilee).

## 1. Item 1: a provable guarantee (what we can say, in plain words)
Setting [P]: each epoch the hook computes a score s in [-1, 1] from the sleeve's delta-adjusted excess return over max(incumbent, full-range twin, range twin). The sleeve's "wealth" W starts at 1 and is multiplied by (1 + lambda s) each epoch, capped at M. Capital weight = w0 x W. Promotion = reaching the cap and staying for the required epochs.

| Statement | In words | Assumption | Status |
|---|---|---|---|
| T1 identity | The curator's scored gain equals (w0 NAV b / lambda)(W - 1) exactly, path by path | none | [P,N] |
| T2 floor | Lifetime scored loss of a sleeve is at most w0 NAV b / lambda | none (scored loss) | [P,N] |
| T3 false promotion | If a strategy has no edge (conditional mean excess <= 0), the chance it ever reaches the cap M is at most 1/M, whatever it does adaptively | no-edge hypothesis | [P,N] |
| T4 luck fee | Expected high-water-mark fee paid to a no-edge curator is at most phi (w0 NAV b / lambda) ln M | no-edge hypothesis | [P,N] |

Evidence: integer-rounding Monte Carlo on the Solidity arithmetic gave 28 promotions in 600 no-edge runs against a bound of 30 [V, tests]; adversarial no-edge curators (coin flips, lotteries, all-in near the cap, volatility doubling after losses) reached 3.4-4.5% against a 5% bound, no violation [N]. Real-data run: the three-line replay (section 4) shows sleeves that lose never get above their 1% start.

What it does not say (must be in the pitch as a limit):
- T3 and T4 depend on the no-edge hypothesis about the world. If the benchmarks are beatable by luck-free but structural effects (e.g. the range twin missing a regime), the bound does not protect. Empirical, not proven.
- T1 and T2 are about scored loss. A single loss larger than b needs the per-epoch loss limit (freeze and slash) for the real bound. A synthetic sleeper that earned trust and then lost 50% in a day cost the vault 8.4 points against passive at a 20% cap (limit 0.2 x 50% = 10 points) [V, three-line replay].
- Slow capacity: an annual information ratio of about 1 needs about 1,800 daily epochs to reach the cap (Kelly-speed limit, T5 in the proofs file).

Why this is a differentiator: the prior art I found [V/S] counts wins or sets limits by hand. A consecutive-wins counter does not say how often luck can pass it when a curator controls risk size. A bound that holds for every adaptive behaviour is the part a judge can check and an auditor can test. Citation base for the idea: test martingales and betting scores (Ramdas, Grünwald, Vovk, Shafer, arXiv 2210.01948).

## 2. Item 3: the standard (proposal, not built)
Problem 05 of the theme guide: curator economics "are bespoke per vault, with no shared standard". Proposal: three small, hook-agnostic interfaces, because everything they read lives in the v4 PoolManager and a reference price.

1. **Benchmark reader** (twins). `snapshot(poolId, tickLower, tickUpper)` records feeGrowthGlobal, feeGrowthInside (initialising the ticks with a 1-wei probe) and sqrtPrice. `twinIndex(snapshotId)` returns the full-range and range-matched twin value ratio and delta at the current price. Read-only from `StateLibrary`. [fee-growth identities verified in fork tests: research/CANARY_FORK_RESULTS.md]
2. **Scorer and receipt.** `score(sleeve)` returns excess and clipped score for an epoch; a fixed event schema `Receipt(sleeve, curator, epoch, leak, navBefore, navAfter, excess, score)` so any indexer can build a leaderboard without trusting the curator or us. (Our hook already emits `Receipt` and `EpochSettled`.)
3. **Fee policy.** `feeOwed(highWater, relativeNav, phi)` with the rule "fee only on excess over the twin", an in-contract cap on phi (Morpho caps performance fees at 50% [V]), and a clawback hook for streaming pay.

What makes it a standard rather than our internals: any vault or curator contract can adopt it by supplying positions and a reference price; the reader and the schema are the shared part. Reference implementation = our CanaryMath library plus the twin reader. Open question [U]: whether to propose it as an ERC-style draft or keep it as a documented interface in the repo; for the hackathon, a documented interface plus a second adopter in the site (any other hook calling the reader) is enough.

## 3. Item 5: can Canary integrate with a real ALM or curator? (feasibility, from docs and source)
Guide text [V]: "None of 759 past submissions integrate Arrakis, Gamma, Bunni, Charm, Gauntlet, or Steakhouse... A genuine integration is close to guaranteed differentiation." README rule [V]: list only what is built.

**Arrakis Modular** [V, ArrakisFinance/arrakis-docs repo, cloned]:
- Vault config: `VaultInfo{ lastRebalance, cooldownPeriod, oracle, maxDeviation, executor, stratAnnouncer, maxSlippagePIPS, managerFeePIPS }`. The vault **owner** sets the `executor`, "who can call liquidity management functions for this vault from offchain", and the safety checks on what the executor does.
- `ArrakisStandardManager.rebalance(vault, bytes[] payloads)`; manager address `0x2e6E879648293e939aA68bA4c6c129A1Be733bDA` on all listed networks, Ethereum included. Uniswap V4 module exists (private module implementation and beacons per chain).
- **Public vaults** are owned behind a multi-day timelock controlled by Arrakis DAO, so we could not set an executor. The flagship public vault is a HOT AMM vault, not a plain v4 LP. **Private vaults** are owned by the depositor (NFT), no timelock.
- Not available to me: contract source for the modules (only docs, a v4 migration example and community data were found public).
- Verdict: **feasible in principle as "Canary contract as executor of an Arrakis private vault"** (graded authority and on-chain scoring over an Arrakis-held position). It does not use graded capital, since a private vault is one depositor's pot. Unverified: payload encoding for rebalance, how to read position value on-chain, whether vault creation is permissionless. Needs the source or a conversation with Arrakis.

**Aera V3 (Gauntlet)** [V, aera-finance/aera-contracts-public, cloned]:
- `BaseVault.submit(bytes data)` is callable by any address in `guardianRoots` (address to Merkle root); the owner sets it with `setGuardianRoot(guardian, root)`; `beforeSubmit`/`afterSubmit` hooks run in the same transaction; operations are validated against the Merkle tree of allowed targets, selectors and calldata constraints. In the lines I read there is no EOA-only check, so a contract guardian looks possible; I did not read the whole contract.
- Verdict: **plausible as "Canary contract as guardian of an Aera vault"** (curators sign intents, Canary verifies, then submits within the Merkle tree). High effort; Aera vault creation may be permissioned (not checked). The reverse is cheaper: an Aera vault owner can whitelist a Canary `deposit` selector for a guardian, an integration on their side that needs no one's permission if we hold a vault.

**Other candidates the guide names:** Gamma, Charm, Steer (Uniswap v3-era ALMs; wrong version for a v4-only project), Bunni (shut down), Steakhouse (a Morpho curator; its vaults are ERC-4626 and permissionless to deposit into, so a fork-tested "idle sleeve capital in a Morpho curator vault" is the most documented path, but it is the crowded idle-capital lane and carries the Bunni-style accounting risk). [U: no vault address checked.]

**Recommendation:** do not build an integration yet. Order by cost: (1) Morpho/Steakhouse ERC-4626 adapter (documented, permissionless, but crowded); (2) Arrakis private-vault executor (best story, needs source or Arrakis contact); (3) Aera guardian (heaviest). Decide by Progress Update 1 (Nov 23); ask Arrakis for module source or a testnet vault now. Never list one in the README until it has a fork test.

## 4. Three-line result (real swaps, exact liquidity; incumbent = passive full-range LP)
Script research/lab/real/three_line.py, chart research/CANARY_THREE_LINE.png. Pool: real v4 ETH/USDC 0.05%, 180 days, ETH 2129 to 1817, passive full-range LP -6.5%. Fees come from the exact-liquidity model of section 5 (matches the chain's feeGrowthGlobal to 0.1%). Betting rule: start 1% of the vault, cap 20%, lambda 0.5, scale b = 1.327% (fixed from the adaptive curator, reused for all), freeze after a one-day loss over 10%. Fee on excess not charged.

| Curator | Naive vault (100% to curator) | Canary vault | Passive | Canary avg / max weight |
|---|---|---|---|---|
| Volatility-adaptive | -19.8% | -6.5% | -6.5% | 0.06% / 1.00% |
| Re-centre at +-2% | -68.4% | -6.5% | -6.5% | 0.03% / 1.00% |
| Rugger (25% loss on day 40) | -39.8% | -6.5% | -6.5% | 0.05% / 1.00% |
| Sleeper (SYNTHETIC: +0.2%/day for 60 days then -50% in a day) | -33.1% | -14.8% | -6.5% | 3.60% / 20.00% |

Reading: when the curator never beats passive, Canary never gives it more than its 1% start and the vault equals passive. The sleeper is the real worst case: it earns the full 20% cap, then loses 8.3 points of vault value against passive before the freeze. Depositor-relevant totals with exact liquidity (vs the twin): re-centre +-2% -61.9 pts, +-5% -32.0, +-12% -13.4, vol-adaptive -13.3, static +-5% -4.2, static +-25% +4.1 (low ETH exposure, not skill). Limits [U]: one 180-day, mostly falling window; strategies and costs modelled; Canary shows protection, not alpha; the sleeper is synthetic. The 0.3% pool was not re-run on the exact model.

## 5. Replay correction: exact liquidity is required (found 2026-11-17)
The earlier replay took the pool liquidity from the `liquidity` field of the v4 Swap event, which is the liquidity AFTER the swap. For a swap that sweeps a dense band and ends in thin liquidity, that hands the hypothetical position almost all of the swap's fee.
- Stable pool USDC/USDT 0.0007%: the approximation overstated the chain's fee growth by 400x to 1,270x (and 10,000x to 48,000x on the 0.0008% pool); the first run showed tight bands earning less than full range, which is backwards. Discarded.
- Fix: `fetch_liq.py` (ModifyLiquidity events from pool creation), `segmentize.py` (rebuild per-tick liquidity, walk every swap's price path, one constant-liquidity segment per row). Validation: reconstructed swap input equals actual input to within the fee itself on 99.99% of swaps; fee growth vs `feeGrowthGlobal` on chain: USDC/USDT 0.0007% ratio 0.999 / 1.000; USDC/USDT 0.0008% 0.950 / 0.984; ETH/USDC 0.05% 0.999 / 0.999 (the old model was 1.031 / 1.017). `feecheck_exact.py` repeats the check.
- Earlier ETH conclusions survive: totals moved by 0.4 to 7.6 points, ranking and sign unchanged.

## 6. Stable-pair replay (exact liquidity)
Pools: real v4 USDC/USDT, no hook, tick spacing 1: 0.0007% fee (553k swaps, 3,400/day, pool LP income about $630/day) and 0.0008% fee (253k swaps). 180 days, price 1.0007 to 1.0008 with an excursion to 1.052 in one block. $1M position, cost 0.1 bp of notional plus $5 gas per re-centre. Scripts: stable_replay.py, stable_oos.py.

| Strategy (APR) | 0.0007% pool | 0.0008% pool |
|---|---|---|
| Full-range passive | 0.03% | 0.02% |
| Static +-0.05% band | 1.96% | 1.30% |
| Static +-0.1% band | 1.89% | 1.34% |
| Static +-0.5% / +-2% | 0.56% / 0.21% | 0.58% / 0.18% |
| Re-centre +-0.05% (36 / 35 re-centres) | -0.78% | -1.19% |
| Re-centre +-0.02% (234 / 250) | -1.84% | -2.01% |
| Vol-adaptive k=2.5 to 10 | 0.01 to 0.49% | 0.39 to 0.66% |

- Out of sample (0.0007% pool, halves of the window): static +-0.05% earned 1.99% then 1.94%; +-0.1% 1.75% then 1.99%; re-centre +-0.05% 1.83% then -3.21% (stablecoin excursions mean-revert, so re-centring buys high and sells low; still -3.1% with zero costs).
- Capacity: the edge shrinks as the position grows, because pool fees are fixed: static +-0.05% earns 2.45% at $100k, 1.96% at $1M, 0.85% at $10M, 0.28% at $50M, 0.09% at $200M (full range 0.05% to 0.015%).
- What it means for Canary: (a) no dynamic strategy beat its own static range, so Canary admits no stable-pair curator, same as ETH; (b) the real value is range choice: a tight static band beats full range by about 1.3 to 2 points a year on a small position, persistently. The range-matched twin gives no credit for that (by design, to avoid paying for range luck), so it must live in the pool's configured baseline, not in capacity. Limits [U]: one 180-day window, no depeg of consequence, two pools, no MEV or gas-market modelling, fees only (no yield on idle).

## 7. Default incumbent: decision
- **Volatile pairs: passive full-range LP, no curator, no fee.** Evidence: every active or concentrated alternative lost to it or tracked it with ETH exposure; with this incumbent the Canary vault equals passive in all three real-data cases and loses at most (cap x loss) in the stress case. It also removes double counting, since the incumbent benchmark equals the full-range twin, which the hook reads from fee growth.
- **Stable pairs: a configured static band as the incumbent baseline (for example +-0.05% to +-0.1% around par), full-range as the floor twin.** Evidence: section 6. Set by the pool deployer, changed only through a timelocked parameter change, never earning curator fees.
- **Two lanes:** (1) configuration lane: a static range change is a parameter change, free of capacity and fee; (2) skill lane: a strategy earns capacity and fee only for dynamic excess over max(incumbent, full twin, own range twin). This keeps "curators are paid only for what passive would not have earned" true without paying for range luck.
- Still open: whether to let the baseline band be re-centred on a slow schedule (the data says re-centring loses on stables), and the per-pool-type default shipped with the hook.
