# Canary: proofs and checks (2026-11-16)

> **Superseded in part (2026-11-18):** the proofs and bootstrap checks here are for the clipped rule. The valid rule's guarantees (loss floor T2', no false promotion T3' when no epoch loses more than b, T3'' otherwise) and their measured behaviour on real series are in `CANARY_JUDGE_REPLAY.md` section 7 and `CANARY_RESEARCH_ROUND2.md` section 2.


Script: research/lab/canary/prove.py. Labels: [P] proved below, [N] numerically checked, [U] not proven / open.

## Setting and assumptions
Filtration F_k (everything observable up to the end of epoch k). Score s_k in [-1,1], F_k-measurable (hook-computed: s_k = clip(e_k/b,-1,1), e_k = hedged excess over max(incumbent, full-range twin, range twin), b a fixed protocol constant). lambda in (0,1] fixed (or F_{k-1}-measurable). Wealth W_0 = 1, W_k = W_{k-1}(1 + lambda s_k); weight in epoch k: w_k = w0 W_{k-1}. Capped version: W~_k = min(M, W~_{k-1}(1 + lambda s_k)); promotion = first k with W~_k = M.
H0 (no edge): E[s_k | F_{k-1}] <= 0 for every k. Assumption about the world, not a theorem.
Scored gain: G_K = sum_{k<=K} w_k * NAV * b * s_k. It equals the real excess P&L of the sleeve when |e_k| <= b.

## Proofs
Lemma 0. Since lambda s_k >= -1, W_k >= 0 for all k.
T1 (identity) [P,N]. W_k - W_{k-1} = lambda W_{k-1} s_k, so sum_k W_{k-1} s_k = (W_K - 1)/lambda, hence G_K = (w0 NAV b / lambda)(W_K - 1), pathwise, no distributional assumption (uncapped regime, i.e. before the cap first binds).
T2 (lifetime floor) [P,N]. From Lemma 0 and T1: G_K >= -w0 NAV b / lambda for all K. Tight: simulations reach -1/lambda exactly (in units of w0 NAV b).
T3 (false promotion) [P,N]. Under H0, E[W~_k | F_{k-1}] <= min(M, E[W~_{k-1}(1+lambda s_k) | F_{k-1}]) (concavity of min(M,.)) <= min(M, W~_{k-1}) = W~_{k-1}: W~ is a nonnegative supermartingale with W~_0 = 1. Let tau = first k with W~_k = M. Optional stopping: 1 >= E[W~_{tau^K}] >= M P(tau <= K). Let K -> infinity: P(promotion) <= 1/M. Holds for every adapted behaviour of the curator, any dependence, any stopping rule.
T4 (luck-fee bound) [P,N]. High-water-mark fee on cumulative scored gain: total fee = phi * max(0, max_k G_k) = phi (w0 NAV b / lambda)(sup_k W_k - 1)^+. Under H0, P(sup W >= x) <= 1/x (same argument with threshold x), so E[min(sup W, M) - 1] = integral_1^M P(sup W >= x) dx <= ln M. Hence E[fee to a no-edge curator, before promotion] <= phi (w0 NAV b / lambda) ln M.

## Checks run
Part A, adversarial no-edge curators (zero-conditional-mean two-point laws chosen from any past information; lambda 0.5, M 20, 2000 epochs, 4000 paths; bound 5.0% and 4.00):
fair coin 4.03% / 3.45; lottery q=.05 4.32% / 3.59; lottery q=.3 4.08% / 3.55; all-in when W>10 4.45% / 3.76; volatility doubling after losses 4.52% / 3.85; more volatility after wins 4.40% / 3.48; tiny steps near the cap 4.45% / 3.41. No violation. Earlier (theory.py): GARCH-type martingale difference 3.8%, skewed zero-mean 4.0-4.4%, negative mean about 0; momentum (H0 false) 15-20%, with strongly positive expected scored gain.
Part B, fee-growth accounting [N, in my Python model of the v3/v4 tick algorithm, not on-chain code]: 27 positions (random ranges, 6000 random swaps crossing ticks, positions minted mid-run) satisfy L*(feeGrowthInside_now - feeGrowthInside_mint) = brute-force per-swap-step fee split, max relative error 3.98e-14. The full-range position's fees equal L * feeGrowthGlobal (62.034837118469675 vs 62.03483711846977). Hypothetical twins (full range and a range twin, neither adding liquidity) started mid-run match brute force exactly; the range twin needs its two ticks initialised (a 1-wei probe).

## What is NOT proven
- H0 itself: that a no-skill strategy has non-positive conditional mean excess over the benchmarks on real pools. Range twin handles static concentration; dynamic effects, fee richness and oracle error can break it. Empirical.
- T1/T2 are about SCORED gain. Real loss equals scored loss only when |e_k| <= b; a rug larger than b needs the per-epoch sleeve loss limit (Leash) for the real bound.
- On-chain behaviour: Solidity fixed-point effects, gas, oracle lag in the hedged return, lazy accrual. A fork test of feeGrowthGlobal against a real full-range position on Unichain/Ethereum is still to do.
- Real-pool replay and multiple regimes; delta-adjusted score cost/accuracy on-chain.
- Novelty versus the literature (one search only).
