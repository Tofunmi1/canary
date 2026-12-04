# Canary (UHI11) core maths and accounting tests

Clean v4-only Foundry project (v4-core + forge-std; no v3 code). Install deps: `forge install --no-git foundry-rs/forge-std Uniswap/v4-core`, regenerate vectors with `python3 script/gen_vectors.py`, run `forge test` (fork tests use ETH_RPC, default https://ethereum-rpc.publicnode.com).

- `src/CanaryMath.sol`: reference-priced position value V_R, holdings, twin fees (feeOwed), betting-wealth capacity rule (clipScore, wealthStep, weightWad). Rounds down everywhere (conservative).
- `test/CanaryMath.t.sol`: 300+300 differential vectors vs a Python Decimal reference, wealth identity fuzz, cap, Monte Carlo of the 1/M promotion bound with integer rounding.
- `test/FeeAccounting.t.sol`: real v4 PoolManager contract, local pool: fee identities (full range = L*dGlobal, range = L*dInside), fee conservation, probe requirement, V_R vs the pool's withdrawals below/in/above range, reference-price arbitrage equivalence.
- `test/ForkRealPool.t.sol`: mainnet fork, real PoolManager, live ETH/USDC 0.05% pool: fee growth per active liquidity vs charged swap fee, twin identities with swaps crossing real ticks, V_R vs real withdrawals, gas of reads.
Not covered yet: the hook itself (sleeves, intents, bond, epochs), delta-adjusted score accrual, oracle.

## Small version of the hook (src/CanaryHook.sol)
A real v4 hook (flags: beforeAddLiquidity, beforeDonate, beforeSwap, afterSwap) that is also the pool's only liquidity manager.
- Curated pool: only the vault can add liquidity; donations are blocked (they would inflate the twins' fee base).
- Sleeves: isolated, salted hook-owned positions per strategy; candidates start at w0 of NAV; sleeve capital is capped by weight.
- Signed intents (EIP-712) executable by anyone; whole-vault value checked at the reference price after every action (leak limit signed by the curator and per-epoch allowance); spot-vs-reference guard.
- Scoring per epoch: delta-adjusted endpoint returns against the incumbent, a full-range twin and a range-matched twin (probe position initialises ticks).
- Capacity: betting-wealth rule (CanaryMath.wealthStep), cap M; HWM fee on excess gains paid in newly minted shares; loss beyond the limit freezes the candidate and slashes its bond; anyone can force a frozen/over-cap sleeve back to its cap.
- Promotion: announce, notice period, then re-key authority (no liquidity moves). Exit in kind needs no oracle.
- Not in this version: native ETH, dead-man fallback, yield module, per-swap convexity accumulator, streaming clawback, Arrakis integration, multi-pool, audit. Size 24,560 B of the 24,576 B limit (16 B margin) with FOUNDRY_PROFILE=deploy, so new features need a module carve-out first (research/CANARY_FEE_POLICY_DESIGN.md). In tests the hook is placed at a flagged address with deployCodeTo; a real deployment needs CREATE2 address mining.
- test/CanaryHook.t.sol: 145 tests pass in the whole suite (fork test excluded; stress cap, dual gate and meter suites included); the original 8 scenario tests (curated pool and donations, exit with dead oracle, value check and manipulation, caps and isolation, epochs/fees with a skilled vs a static candidate, promotion, freeze/slash/deleverage, deposit guards).
