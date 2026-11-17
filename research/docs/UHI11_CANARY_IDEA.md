# Canary: earn-your-capital curated liquidity for Uniswap v4 (UHI11 draft)

> **Updated 2026-11-18:** capacity is no longer AIMD (win: w += a, loss: w /= 2). It is the betting wealth `W <- min(M, W * max(0, 1 + kappa x))`, weight `w0 * W`, with a stress cap, a dual gate (raw return not far behind the full-range twin) and a loss floor. Real-data numbers in this file predate three-window testing; current numbers are in `research/CANARY_RESEARCH_ROUND2.md`.


Date: 2026-11-16. Status: LOCKED by the user 2026-11-16 (project name Canary). Labels: [V] verified in a source, [D] derived/simulated by me, [U] unverified/not built. Related: research/CANDIDATE_PASSIVE_TWIN_FEE.md, research/CANARY_REPLAY_RESULTS.md, UHI11_LOCKED_IDEA.md (Leash, the safety layer).

## One sentence
Every strategy starts with 1% of the vault and earns the rest: its capital grows only while it beats the incumbent and a passive twin in the same v4 pool, and the curator is paid only on what passive would not have earned.

## Problem (guide problems, own words)
- Depositors cannot tell skill from luck or from market exposure (problem 03). A curator with a tight range in a fee-rich week looks brilliant and is paid a performance fee for it.
- Upgrading a strategy today means all-or-nothing trust or withdraw-and-redeposit (white space 04); new strategies cannot prove themselves without capital, and incumbents cannot be challenged.
- Curator economics are bespoke per vault (problem 05).

## Mechanism
1. Sleeves. Each strategy version is an isolated, salted, hook-owned sub-account with its own NAV-per-share index. Incumbent v1 holds most of the capital; a candidate starts at w0 (1%) and is capped at w_max.
2. Intents. The curator computes off-chain and signs an EIP-712 intent (target positions, max leak, expiry, nonce). Anyone may execute; the hook verifies signature and bounds and checks value at the end of one unlock (Leash). Off-chain strategy plus on-chain verification is the guide's white space 01.
3. Scoring per epoch, delta-adjusted so market exposure cancels: e = h_cand - max(h_incumbent, h_full-range twin, h_range-matched twin).
4. Capacity (betting wealth, clipped and capital-coupled; see research/CANARY_RESEARCH_ROUND2.md Round 4): W <- min(M, W * (1 + kappa * c * max(x, -b))), weight w0 * W * c, c = executed fraction under the stress cap, kappa = 1/b; loss beyond the bond-sized limit -> freeze. No vote, no auction.
5. Promotion: only after M consecutive epochs at w_max plus a notice and opt-out window. The hook owns every position, so promotion re-keys signing authority; no liquidity has to move and nobody withdraws and redeposits.
6. Fee: high-water mark on relative NAV r = NAV per share / twin index, so curators are paid only for excess over passive. Streaming clawback charged to the bond.
7. Exit: in-kind withdrawal is always available, including when a curator disappears (dead-man fallback intent).
8. Receipts: one event per action (curator, leak, NAV before/after, mode): the on-chain track record and leaderboard source.

## Maths [D]
```
Position value   V_R = L[(1/s - 1/s_b) R + (s - s_a)],  s = clip(sqrt(R), s_a, s_b)      (corrected 2026-11-16; earlier form was wrong below range)
Holdings / delta x = L(1/s - 1/s_b);  delta = x R / NAV
Full-range twin  T(t) = [2 sqrt(R_t) + dg0 R_t + dg1] / (2 sqrt(R_0)),  dg = change in feeGrowthGlobal (per liquidity) since entry
Range twin       static position at the candidate's entry range; fees from getFeeGrowthInside (1-wei probe initialises ticks)
Delta-adjusted epoch return   h = sum [ dNAV/NAV - delta dR/R ]  ~ fees - LVR - costs
Capacity         w' = min(w_max, w + a) on win; w/2 on loss. Independent wins: w* = 2ap/(1-p)
Bond sizing      bond >= w_max * NAV * lambda * n   (lambda = per-epoch sleeve loss limit, n = epochs a drain needs)
Fee              phi * max(0, r - r_HWM)
Inventory-preserving re-range (zero swap cost)   1/s_b = 1/s - x (s - s_a)/y
```
Literature basis for the LVR scale (about sigma^2/8 a year for full range): Milionis, Moallemi, Roughgarden, Zhang; from memory, not re-verified.

## Architecture (planned)
- CanaryHook (v4 hook): sleeve accounting, intent verification, end-of-unlock value check, epoch scoring, betting-wealth capacity, bond, fee, receipts, exit.
- Twin readers via StateLibrary (feeGrowthGlobal, getFeeGrowthInside) [U: confirm exactness by fork test].
- Reference price R from an oracle wrapper plus a second source; mode machine (Normal / Degraded / Frozen) on staleness or disagreement.
- Optional integration: Arrakis Modular private vault, with the Canary executor as its `executor` [V: Arrakis docs show VaultInfo.executor and rebalance(); integration not built]. Do not list as a partner integration unless built.
- Strategies are plug-ins: ship 2-3 simple sample curators (wide static, volatility-adaptive, a deliberately bad one, a rugger) so the example shows the canary sorting them.

## Evidence so far (simulated, crude) [D]
- Year of real ETHUSDT 5-minute closes and volume (105,122 bars, ETH 3080 -> 1820, one bear year); fee model calibrated so the passive twin breaks even; rebalance cost 7 bp + gas.
- Capacity tracks quality: adaptive candidate average weight 0.4% (poor pool), 4.9% (fair), 11.7% (rich); vault effect about 0 / +140 / +670 bp/yr vs staying 100% incumbent (full-twin benchmark, hedged scoring).
- Raw (non-delta-adjusted) scoring starves good strategies (1.8-3.4% vs 4.9-11.7%): the market does not cancel in a same-pool comparison unless delta is adjusted.
- Range-matched twin: a no-skill static +-3% range earns 2.5% weight and $36k-181k/yr curator revenue against the full twin only, and 0 against the range twin. Adaptive re-ranging beat its own static twin by -5.0%/yr in the fair pool, so its earlier apparent alpha was range choice.
- A malicious candidate is indistinguishable until it rugs; cost 0.1-1.2% of the vault per event at the weights reached.
- Limits: one path, 25 overlapping windows (about 3 independent), bar-close fee attribution, no real pool liquidity, no MEV, tight (+-0.75%) strategy discarded as an artefact. Calibration errors in earlier attempts are recorded in the results file.

## Prior art and honesty
- Yearn V3: strategies added with max_debt 0 and raised by a role; DebtAllocator and keepers reallocate by APR within limits [V docs.yearn.fi]. Performance-gated capacity is a guide prompt (04.04). Not claimed as new: capacity from performance.
- Arrakis and Aera have oracle-valued before/after checks [V Arrakis docs; Aera from search summary]. Derive charges only above a spot benchmark; Smilee benchmarks to a same-range LP [V gitbooks]. Not claimed as new: benchmark-relative fees in general.
- CORRECTED 2026-11-17 (research/CANARY_SPEC_RESEARCH.md): AgentFloat (X Layer, May 2026 hackathon) already has on-chain shadow-vs-active strategy scoring with a consecutive-wins promotion counter, per its README (self-reported, status inconsistent). Do not claim on-chain performance-gated promotion as new.
- Claimed new, still to verify against AgentFloat's code (directory keyword check, 759 rows; absence is not proof): graded capacity from a paired live comparison of isolated LP sleeves, scored against a full-range twin and a range-matched twin read from v4 fee-growth state, delta-adjusted, with bond/slash, fee on excess only, and migration by re-keying authority.
- Not claimed: strategy alpha. A rug cannot be detected before it happens; only its size is bounded.

## Tests and plan
- Differential test of V_R and twin index against a Python reference; fork test that feeGrowthGlobal reproduces a real full-range position's fees to the wei.
- Stateful invariants: sleeve loss <= bound; exit always possible; fee <= phi * excess; capacity never exceeds w_max; promotion needs M epochs.
- Exploit suite: sandwiched rebalance, manipulated-spot mint, nested swap, donate, stale oracle, replayed or expired intent, sandbagging the incumbent, end-of-epoch risk timing.
- Real-pool replay on v4 swaps (not yet done) replacing the Binance-based model.
- Frontend: canary board (stacked area of capital by strategy over a replay, table of wins, excess, bond, status), depositor panel, curator intent form, "break it" tab, receipts. Replay mode needs no wallet.

## Open risks
Oracle dependence; autocorrelated wins raising false capacity (hence the M-epoch gate); lazy on-chain accrual of delta-adjusted returns needs frequent events and fresh oracle reads; who funds the canary slice (opt-in adaptive depositor class or curator capital); the ramp pays curators little, the real incentive is promotion.

## Submission form text (final)
Project Name: Canary
Project Description: Canary is a Uniswap v4 hook for curated liquidity where every strategy has to earn its capital. A curator signs a new strategy (EIP-712) and it runs in its own isolated sleeve with 1% of the vault, side by side with the incumbent in the same pool. Each epoch the hook scores it on delta-adjusted returns against the incumbent and two passive "twins" (a full-range LP and a static LP at the strategy's own starting range, both read from v4 fee-growth state). Its capital rises after a win and falls after a loss, so a bad or malicious strategy can only cost its own small sleeve. A strategy that keeps winning replaces the incumbent by re-keying authority, with a notice and opt-out window, so nobody withdraws and redeposits. Curators earn a high-water-mark fee only on what a passive LP would not have earned. Depositors can always exit in kind. Strategies run off-chain as signed intents; the hook verifies the outcomes on-chain.
Partner integrations: none built (do not list Arrakis unless it is built).

## Real-data update (2026-11-17), see research/REAL_REPLAY_RESULTS.md
- 180 days of real mainnet v4 ETH/USDC swaps (0.05% and 0.3% pools); fee model validated against on-chain feeGrowthGlobal within 1-3%.
- No tested active strategy beat the passive twin on depositor-relevant scoring in either pool; Canary (betting rule) left candidates at about 0.3% weight; naive full-capital curators lost 10-60 points vs passive in six months.
- The earlier per-bar hedged score overstated active strategies; the hook's endpoint scoring is the right one.
- Proposals pending decision: passive full-range default incumbent; keep betting rule; pitch the protection story and do not claim an active strategy beats passive unless one is found on held-out data.
