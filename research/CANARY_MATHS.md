# Canary capacity as a betting game: theorems, checks, limits (2026-11-16)

> **Superseded in part (2026-11-18):** the betting rule here uses the clipped step `s = clip(x/b, -1, 1)`. It is not a valid test for skewed LP series. The current rule is `W <- min(M, W * max(0, 1 + kappa x))` with kappa = 1/b and b at least the stop level; see `research/lab/real/pools/theory.py`, `CANARY_JUDGE_REPLAY.md` section 7 and `CANARY_RESEARCH_ROUND2.md` section 2.


Scripts: research/lab/canary/theory.py (synthetic checks), bet_vs_aimd.py (real-data replay comparison). Labels: [P] proved here (short proofs below), [N] checked numerically, [U] unverified/prior art not settled.

## Setup
Epoch k: hook measures hedged excess e_k = h_cand - max(h_incumbent, h_fullrange_twin, h_range_twin) on-chain. Score s_k = clip(e_k / b, -1, 1), b a fixed protocol constant. Bet fraction lambda in (0,1]. Wealth W_0 = 1, W_k = min(M, W_{k-1}(1 + lambda s_k)). Capital weight during epoch k: w_k = w0 * W_{k-1} (cap w_max = w0 M). H0 (no edge): E[s_k | F_{k-1}] <= 0.

## Results
T1 [P,N] Conservation identity (uncapped wealth): the vault's scored gain G_K = sum w_k NAV b s_k = (w0 NAV b / lambda)(W_K - 1), pathwise, any distribution. Proof: W_k - W_{k-1} = lambda W_{k-1} s_k. Checked: max error 1e-9 to 1e-13 over 3000 paths per null.
T2 [P,N] Lifetime floor: W >= 0 so G_K >= -w0 NAV b / lambda (bound on SCORED shortfall; tight, the sims hit -2.000 = -1/lambda). The actual loss bound also needs a per-epoch sleeve loss limit <= b (Leash's value check); clipping hides a rug larger than b.
T3 [P,N] False promotion: under H0, P(sup W >= M) <= 1/M (Ville), also at any stopping time, and the cap min(M, .) keeps the supermartingale property. Checked at lambda 0.5, M 20 (bound 5.0%): iid uniform 3.97 / 4.33%, skewed zero-mean 4.40 / 4.03%, GARCH-type martingale difference 1.87 / 3.80%, negative mean 0.03 / 0.00% (250 / 1000 epochs). It FAILS when H0 fails: AR(1) momentum gave 14.8 / 20.4%; there excess is predictable and the vault's expected scored gain is strongly positive (uncapped mean +534), so the failure is economically benign.
T4 [P,N] Luck-fee bound: HWM fee on G equals phi (w0 NAV b / lambda)(sup W - 1); since E[min(sup W, M)] <= 1 + ln M under H0, E[fee to a no-edge curator] <= phi (w0 NAV b / lambda) ln M. Checked E[min sup W] 3.02-3.68 vs bound 4.00.
T5 [N] Speed limit (Kelly): with s ~ mean mu, sd sigma, lambda* = mu/sigma^2, growth g = mu^2/(2 sigma^2) per epoch, time to promotion about ln M / g. Simulated median epochs to reach M = 20: per-epoch IR 0.05 (annual 0.96): 1805 (theory 2397); 0.10 (1.91): 456 (599); 0.20 (3.82): 119 (150); 0.30 (5.73): 56 (67). Consequence: any rule with false-promotion <= 5% needs years to certify an annual-IR-1 strategy; the canary caps risk, it cannot certify quickly. (Standard sequential-testing limit; stated, not new.)

## Real-data comparison (Binance ETH year, 25 overlapping 120-day windows, hedged scoring, b = 3 sd of daily hedged excess = 0.44% / 0.49%, lambda 0.5, M 20, benchmarks = incumbent + full twin + range twin)
| fee level | candidate | rule | avg weight | ever reached cap | vault effect bp/yr | curator revenue $/yr | mean worst scored loss (bp NAV) |
|---|---|---|---|---|---|---|---|
| fair | adapt | AIMD | 3.55% | 12/25 | +112.5 | 86,896 | -0.35 |
| fair | adapt | BET | 0.41% | 0/25 | +16.9 | 5,796 | -0.58 |
| fair | mal | AIMD | 3.42% | 11/25 | -90.3 | 57,537 | -56.6 |
| fair | mal | BET | 0.28% | 0/25 | -35.7 | 2,385 | -15.5 |
| fair | static3 | AIMD | 0.02% | 0/25 | +1.0 | 0 | -0.21 |
| fair | static3 | BET | 0.23% | 0/25 | +4.1 | 0 | -0.51 |
| rich | adapt | AIMD | 9.71% | 25/25 | +555.2 | 992,152 | 0 |
| rich | adapt | BET | 9.50% | 22/25 | +394.8 | 898,404 | 0 |
| rich | mal | AIMD | 9.40% | 25/25 | -131.0 | 457,511 | -38.3 |
| rich | mal | BET | 8.28% | 22/25 | -72.8 | 462,318 | -27.1 |
| rich | static3 | AIMD | 0.02% | 0/25 | +3.3 | 0 | 0 |
| rich | static3 | BET | 0.12% | 0/25 | +8.6 | 0 | -0.06 |
Reading: the betting rule is safer (rug damage 1.4-3.7x smaller) and has guarantees, but slower: in the fair pool it gives the adaptive candidate 0.4% instead of 3.55%, and curator revenue falls accordingly. Provable safety costs speed (T5). Do not sell it as strictly better.

## Prior art (one search; not exhaustive) [U]
Test martingales as betting wealth, Ville's inequality and anytime-valid inference are established (Shafer and Vovk game-theoretic statistics; e-process literature): https://pure.royalholloway.ac.uk/files/58243214/Game_Theoretic_Statistics_and_Safe_Anytime_Valid_Inference_SAVI_.pdf . A 2024 paper treats a test-martingale wealth process as a capitalised asset with Markowitz positions: https://arxiv.org/pdf/2406.15867 . I found nothing combining these into a fund-manager promotion and fee rule. Claim: new application and package (identity T1 linking vault P&L to test wealth, fee bound T4, promotion bound T3, hook-level construction with on-chain-measured benchmarks), not new statistics. Online-learning allocation (Hedge) regret bounds are the nearest alternative framework and were not compared.
