# Canary fee policy: a bounded, depositor-chosen dynamic fee (design, 2026-11-18)

Status: design only (research phase). Not built: the hook is 16 B under the size limit and needs another carve-out first (below).

## Why
In the 0.01% and 0.05% volatile tiers no strategy can beat the full-range twin (perfect-timing ceiling <= 0.5% APR; JIT and a
swap-level A/B of fee policies also fail: `CANARY_JUDGE_REPLAY.md` sections 9 and 10). The pool's surplus is paid to arbitrageurs:
per $ of in-range liquidity ETH/USDC 0.05% earns +2.28% in fees and loses 2.55% to adverse selection (net -0.27%); ETH/USDT -0.72%.
A fee that rises when the pool is off its reference takes part of that back. Modelled (first order, 0.5%/1h Chainlink-style feed,
retail swaps the rule surcharges by mistake counted as lost): full-range twin hedged APR -0.70% -> +1.06% (ETH/USDC),
-0.94% -> +5.31% (ETH/USDT). This helps depositors; it does not create strategy winners, and it cannot be proven by an on-chain
A/B in under half a year (t = 1.2 at a 5% share, 181 days), so it is a governed setting, not an earned weight.

## Mechanism
Pool created with the dynamic-fee flag; the hook's `beforeSwap` returns `lpFee | OVERRIDE_FEE_FLAG`.
- m = spot/feed - 1 (from the sqrt prices the hook already reads: spot from slot0, feed from `IRefOracle.latest()`).
- A swap *corrects* the deviation if it trades against it: (spot > feed and zeroForOne) or (spot < feed and oneForZero).
- fee = base for non-correcting swaps; for correcting swaps fee = clamp(alpha * |m|, base, cap).
- Feed stale (older than maxOracleAge), reverting, or price 0: fee = base. The swap is never blocked.
- One oracle read per swap: `beforeSwap` reads it and parks (price, time) in transient storage; `afterSwap`'s checkpoint logic reuses it.
  Net extra gas about +5k per swap on top of the meter's +54k (an oracle call is about 8-10k; the checkpoint read it replaces is saved).

## Parameters and their bounds
Parameters live in the hook, settable by the incumbent curator through a proposal with a notice period equal to the promotion notice
(depositors can exit in kind before it takes effect). Hard bounds are immutable, set at deployment, so no proposal can exceed them:

| parameter | default | immutable bound |
|---|---|---|
| base fee | pool tier (5 bp) | tier .. 2x tier |
| alpha | 0.5 | <= 0.7 |
| cap | uncapped is best in the replay; set 300 bp | <= 500 bp |
| deadband | 0 | <= feed deviation threshold |

Replay sweep (`lab/real/pools/feesweep.py`), net per $ in-range liquidity APR, gain over base (ETH/USDC 0.05% | ETH/USDT 0.05%),
feed 0.5%/1h: alpha 0.5, cap 20 bp -0.01 | +0.77; cap 50 bp +0.18 | +0.92; cap 100 bp +0.37 | +1.05; no cap +0.93 | +1.70.
Feed 0.25%/1h (alpha 0.5): no cap +1.04 | +1.84. Most of the gain comes from swaps at large deviations, so a tight cap gives most
of it away; the bound exists for oracle failure, not for tuning. Retail volume surcharged by mistake (feed lag): 2.6-5.8%
(alpha 0.5); arbitrage volume kept at 80-91% (the rest moves to other venues, already counted in the numbers).

## Failure modes and answers
- **Feed lag charges retail.** The feed moves on a 0.5% deviation or 1h heartbeat, so 5-6% of volume is surcharged without being
  arbitrage. Counted as lost in the numbers above. A finer feed halves it (0.25%: 2.6%).
- **Feed manipulation or a bad round.** Bounded by cap and by never blocking swaps; the fee applies to one swap at a time and goes to LPs
  (the depositors), not to the curator. A curator cannot profit by pushing the feed unless it also holds the counterparty position.
- **Curator sets a bad policy.** Bounded by the immutable limits; depositors have the notice period and in-kind exit; the policy is a
  public setting with an event log, so it can be judged by anyone.
- **Fee income is not curator income.** The surcharge accrues to LP positions (all sleeves and the twin) through the pool's normal fee
  growth, so the existing scoring is unchanged and a candidate cannot win by setting the fee.
- **Counterfactual is model-based.** The numbers above are a first-order model on real swaps (arb size proportional to deviation).
  The only real test is a live pool; hence shadow mode.

## Shadow mode (the first deployment step)
Run the rule without applying it: in `beforeSwap` compute the would-be fee and emit it (swap-level event: spot, feed, would-be fee, size,
direction). After N weeks measure how much of the surcharged volume looks like retail (not followed by a reversing swap within K blocks)
and what arbitrage volume does, before turning the override on. Cost: one event per swap (about 2k gas).

## Size plan (the hook is 16 B under the limit)
The fee function is pure: `feeFor(spot, feed, zeroForOne, base, alpha, cap)` goes in the meter module (as `gapLoss` and `recover`
already did); the hook adds one external call and the flag, about 150-250 B. Candidates to free that room: move `intentDigest` and
the EIP-712 hashing to the module (about 300 B); or move `forceDeleverage` and `stopSleeve` pre-checks into a view helper in the module.

## Addendum: creation-time requirement (2026-11-18)
The dynamic-fee flag cannot be added to a pool later (the fee value can change; the flag cannot). A Canary pool must therefore be created with the dynamic-fee flag in v1 even if the policy ships later, with: `updateDynamicLPFee(key, base)` at initialization (only the hook may call it) and the base fee returned as the override in shadow mode, since a dynamic pool charges 0 until a fee is set. Routers must simulate `beforeSwap` for a hooked pool; keep the fee a pure function of (spot, feed round, direction) so a simulation equals the execution.
