# Canary fork tests, accounting and maths verification (2026-11-16)

Project: canary/ (Foundry 1.5.1, solc 0.8.26, via_ir, v4-core only). `forge test`: 19 tests, all pass after fixing two test-tolerance mistakes of mine (below). Fork: Ethereum mainnet block 26,429,182 via publicnode, real PoolManager 0x000000000004444c5dc75cB358380D2e3dE08A90, live ETH/USDC pool (fee 500, spacing 10, poolId 0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27), tick -201235 (about $1,823), active liquidity 9.3e16.

## What passed
1. V_R vs independent Python Decimal reference: 300 random vectors (x, y, V all within 1e-9 relative plus one token0 unit); leak vectors (mint at distorted spot, oracle R): 300/300. Worst V_R relative error 1.26e-3, only on the smallest vectors (values of a few token units) where one-unit flooring of x dominates; realistic sizes are far below.
2. V_R vs the real PoolManager's withdrawals (local pool and mainnet fork): below, in and above range, x and y within 2 wei, value within rounding. Reference-price check: spot manipulated to tick 450, arbitrage back to R, withdraw: V_R(R) equals the realised value.
3. Fee accounting on the real PoolManager contract: full-range twin fee = L * delta(feeGrowthGlobal) and range twin fee = L * delta(feeGrowthInside) to within 1 wei, 512 fuzz runs of 14 swaps each crossing initialised ticks. Conservation: credited fees equal charged fees to within 94-96 wei out of 2.4e16 (rounding over 40 swaps; credited is slightly above my floor-rounded estimate of charged).
4. Range twin needs a probe: after a 1-wei probe initialises the ticks, inside growth stops accruing while price is out of range (4.07e34 vs global 8.16e37); uninitialised ticks give no usable reading.
5. Mainnet fork, live pool: 40 of 40 small swaps with no liquidity change satisfy feeGrowth(global) * activeLiquidity = fee charged (gap at most 2 base units, rounding); twin identities exact to 1 wei with 30 mixed swaps of 0.5-60 ETH crossing real ticks (-201235 to -199803, narrow range left); V_R matches real withdrawals in range and out of range (both directions).
6. Wealth rule in integer arithmetic: pathwise identity lambda*sum(W_{k-1} s_k) = W_K - W_0 within 1e-15 relative (20,001 fuzz runs), cap and non-negativity hold; Monte Carlo of a fair-coin no-edge curator, lambda 0.5, M 20: 28 promotions out of 600 (bound 5% = 30).
7. Gas (cold reads on fork): getFeeGrowthGlobals 10,640; getFeeGrowthInside 17,800; getSlot0 1,081; valueAtR 2,450.

## Things the tests taught me
- Protocol fees are ON on mainnet: protocolFee = 512125 = 125 pips in both directions (0.0125%), so a trader pays about 0.0625% on this pool while LPs still receive the 0.05% lpFee. LP fee-growth accounting is unaffected (test 5), but my replay's rebalance cost assumption (7 bp total) should use the protocol fee too.
- My own test mistakes (not library bugs): V_R tolerance ignored one token0 unit of flooring; wealth-identity tolerance guessed too tight (fuzzer found 975 wei on 1.2e19). Fixed by deriving the tolerance, not by loosening blindly.
- v4-core needs via_ir with its own optimizer settings to compile the PoolManager; using the same settings fixed a stack-depth error.
- The old V_R formula was only found wrong by hand-checking in Python; the Solidity suite tests only the corrected one (below-range case would have failed against the real pool).

## NOT covered (open)
The hook itself (sleeves, EIP-712 intents, end-of-unlock value check, bond, epochs, promotion); delta-adjusted score accrual on-chain (lazy accrual, oracle lag); the no-edge assumption H0 on real pools; replay on real v4 swaps; oracle integration; exploit suite (donate inflating feeGrowthGlobal, nested swaps, rounding-direction withdrawals).
