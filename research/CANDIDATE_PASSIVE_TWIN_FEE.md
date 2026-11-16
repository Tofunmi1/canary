# Candidate: Passive-Twin Fee (benchmark-relative curator pay)

Date: 2026-11-16. Status: CANDIDATE, parked. Not locked, not tested. Labels: [V] verified in a source, [D] derived by me, untested, [U] unverified.

## One sentence
A curator is paid only on what a passive full-range LP in the same pool would not have earned.

## Problem
Performance fees (high-water mark on absolute NAV) pay curators for market beta and fee-rich periods that a lazy LP also earns. Guide problem 03 (no way to verify a manager's track record) and problem 05 (no shared curator economics standard); Prompt 04 HWM fees.

## Mechanism [D]
- A full-range position is always in range, so its fees per unit of liquidity equal the PoolManager's feeGrowthGlobal0/1. Readable in O(1) by a hook. (Must be confirmed by a fork test: feeGrowthGlobal reproduces a real full-range position's fees to the wei.)
- Twin index per unit of entry capital, token1 units: T(t) = 2*sqrt(R_t) + (dg0*R_t + dg1) / (2*sqrt(R_0)), dg = change in feeGrowthGlobal since start (X128 scaling to handle).
- Relative NAV per share r(t) = NAVps(t) / T(t). Curator fee = high-water mark on r, not on NAVps. Late depositors use their own entry snapshot, so no loop over depositors.
- Conservation identity to test: NAV_vault - NAV_twin = curator excess; fee <= rate * excess.
- Pitch line: "A curator is paid only if they beat what you'd have made doing nothing."

## Prior-art check
- Directory (759 rows, keyword): 0 hits for twin, hurdle, full-range, relative performance, versus HODL, fee growth; 1 "benchmark" (AVS Oracle Hook, unrelated); APR LinkHook (UHI2) benchmarks swap fees to ETH staking, not curator pay; HYDRA (UHI9) is swap-level counterfactual replay. [V by keyword; absence is not proof]
- Outside: Derive vaults charge only above a spot-asset benchmark (https://docs.derive.xyz/vaults/fees); Smilee measures APY against an LP with the same range (https://smilee-finance.gitbook.io/arbitrum-docs/impermanent-gain/earn/payoff-apy-and-performance); Charm Alpha Passive vaults (https://medium.com/charmfinance/introducing-alpha-passive-95d0f76436a4). Benchmark-relative fees exist elsewhere; I found no vault using a full-range LP twin from fee-growth state. Search was limited.

## Weaknesses
1. Full-range twin is a weak benchmark; add a second twin (curator's static starting range, needs a dust probe to initialise ticks) and require beating both.
2. Curator can add risk to beat the twin; HWM plus streaming clawback limits, does not remove.
3. Needs reference price R for valuation; claim that r is less sensitive to oracle error than NAV is untested.
4. Fee/accountability layer only; no strategy alpha, no execution protection.

## Relation to Leash
Could be the fee layer inside Leash (see UHI11_LOCKED_IDEA.md), or a standalone idea.

## First test
Fork test: feeGrowthGlobal vs a real full-range position's fees, exact to the wei.

## Extension A: refund-the-gap (symmetric twin contract) [D, untested]
Besides paying only above the twin, the curator's bond refunds part of any shortfall versus the twin (capped by the bond). Promise to depositors: "Beat passive or get the difference back." Risk: option-like payoff (capped downside, uncapped upside) encourages tail risk; cap refund and size bond proportional to AUM.

## Extension B: strategy canary (white space 04 migration + Prompt 04.04 capacity) [D, untested]
A new strategy version v2 gets a small live capacity slice (funded by the curator's own capital or opted-in depositors). Its weight grows by a fixed step per epoch only while its relative NAV r2 beats the incumbent's r1 by a margin, and falls back otherwise. Deterministic, no vote, no auction. Directory keyword check (759 rows): canary 0, strategy version 0, incumbent 0, gradual rollout 0, meta-vault 0; migrat 1 (xRange, cross-chain, unrelated). Absence by keyword is not proof.

## Why the twin may be the base primitive
One comparable number r (excess over the pool's own passive twin) feeds: HWM fee (Prompt 04.01), curator leaderboard (white space 03), performance-gated capacity (04.04), multi-manager allocator (02.03), canary migration (white space 04).

## Extension B in depth (2026-11-16)
Structure: vault = sleeves. Each strategy version is a salted hook-owned sub-account with its own NAV per share index. Incumbent v1 holds most capital; candidate v2 starts at w0 (e.g. 1%) and is capped at w_max (e.g. 20%) of NAV.
Structural bound: even a fully malicious v2 can lose at most w_max * NAV, because sleeves are isolated accounts. No statistics needed for this.
Paired comparison: both sleeves live in the same pool at the same time, so the market factor cancels in r2/r1. The twin is then only an anti-sandbagging check: win requires r2 >= max(r1, twin) * (1 + h), because a curator controlling both versions could sandbag v1, but cannot move the twin.
Rule (AIMD, deterministic): win -> w += a (capped at w_max); loss -> w *= 1/2; sleeve loss beyond bond -> freeze (w = 0).
Closed form [D, sim-confirmed]: with iid win prob p per epoch, stationary capacity w* = 2ap/(1-p). A zero-skill candidate (p = 0.5) holds about 2a on average whatever its variance.
Sim (research scratch, 4000 paths x 180 epochs, a = 1%, w0 = 1%, w_max = 20%, halve on loss):
  p=0.5 iid: mean w 1.99% (theory 2.00%), P(reach 20%) 0.03%.
  p=0.5 with win persistence q=0.7: mean 2.66%, P(reach 20%) 3.80%.
  p=0.4 q=0.7: mean 2.00%, P(reach) 2.48%.
  p=0.7: mean 4.66% (theory 4.67%), P(reach) 7.9%. p=0.8: mean 7.76% (theory 8.0%), P(reach) 60%.
Honest limit: wins are autocorrelated in trending regimes, which raises false capacity; promotion to incumbent must therefore require M consecutive epochs at w_max plus a notice and opt-out window, not capacity alone.
Migration is atomic with no liquidity moving: the hook owns all positions, so promotion re-keys signing authority from v1 to v2 (v2 may then reposition inside bounds in one unlock). Depositors keep in-kind exit throughout.
Gaming to handle: sandbagging the incumbent (twin check); end-of-epoch risk timing (sample r at a blockhash-seeded random block, no auction); oracle manipulation inflating r (reference-price guard, two sources); who funds the canary slice (opt-in "adaptive" class of depositors or curator capital).
Prior art: Yearn V3 adds strategies with max_debt 0 and a role raises it manually; DebtAllocator plus keeper bots reallocate by APR with min/max constraints (https://docs.yearn.fi/developers/smart-contracts/V3/periphery/DebtAllocator, https://docs.yearn.fi/developers/v3/yield_optimization). Performance-gated capacity is in the UHI11 guide (Prompt 04.04). Not claimed as new: capacity from performance. Claimed as new (by keyword check only): on-chain AIMD from a paired live comparison of LP sleeves inside a v4 hook, authority-re-key migration.
Example: replayed pool path with four candidates (skilled, flat, bad, malicious); chart of sleeve weights over time; malicious loss capped at w_max.
