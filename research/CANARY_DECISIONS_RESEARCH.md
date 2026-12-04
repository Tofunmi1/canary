# Canary: the six owner decisions, researched (2026-11-25)

These are the six decisions the build-time research left to the owner. For each: what was checked, what it showed, and the pick I recommend. Picks are [P] proposals until approved. Nothing here is committed or decided.

Labels as in the spec: [M] measured in our files or code, [D] derived, [W] web source (secondary where noted), [P] proposal, [?] open.

Script and output: `research/lab/real/pools/decisions_research.py`, `o_decisions_research.txt`. Market proxy for section 5: Binance 1-minute closes (ETHUSDT, BTCUSDT), three 181-day windows, feed rebuilt as a 0.5% deviation / 1 hour heartbeat push feed with zero latency (a real feed is slightly worse), pool spot modelled as sitting at the edge of its no-arbitrage band.

---

## 1. Gap-loss definition: own loss or twin-relative

**Question.** The stress cap needs the worst loss of a sleeve in a 20% price gap. Three candidate definitions: the sleeve's own hedged loss (prototype), the hedged shortfall against the full-range twin (spec table, current slice), and the raw (unhedged) shortfall against the reserve, which is what a depositor actually loses compared with keeping the money in the reserve.

**Result [M, analytic].** Loss as a share of the sleeve's own value, G = 20%:

Centred ranges (delta 0.5), half-width in log price:

| w | Own hedged | Hedged vs twin (slice) | Raw vs reserve |
|---|---|---|---|
| 0.002 | 9.96% | 9.49% | 9.49% |
| 0.05 | 8.99% | 8.43% | 8.43% |
| 0.2 | 5.79% | 5.24% | 5.24% |
| 0.8 | 1.69% | 1.13% | 1.13% |

Off-centre ranges (w = 0.1, price at relative position p inside the range):

| p | delta | Own hedged | Hedged vs twin | Raw vs reserve |
|---|---|---|---|---|
| 0.00 | 1.00 | 15.12% | 14.66% | 9.44% |
| 0.25 | 0.74 | 12.05% | 11.59% | 9.18% |
| 0.50 | 0.49 | 9.18% | 8.62% | 8.38% |
| 0.75 | 0.24 | 12.73% | 12.17% | 9.24% |
| 1.00 | 0.00 | 15.67% | 15.11% | 9.54% |

Size ceilings under a budget `B` (fraction of pool, capped at 100%): candidate with 0.05% of pool: wide range w = 0.8: own 2.96%, twin-relative 4.41%; incumbent with 2% of pool: w = 0.2: own 34.5%, twin-relative 38.2%.

**Reading.** For centred ranges the raw shortfall against the reserve equals the hedged shortfall against the twin. Off-centre, the hedged-vs-twin number is larger than the raw shortfall in every row, so it upper-bounds what depositors lose against the reserve. It is also exactly the unscored tail of the excess score that the spec assigns to the stress cap. Own loss adds about half a point of margin for tight ranges and up to about 50% for wide ones, but it counts a hedged loss that the reserve would suffer too, so it spends capacity without protecting depositors further.

**Pick [P]: twin-relative, as in the slice and the spec table.** This reverses my earlier lean toward own loss, which I took before computing the raw shortfall. If more margin is wanted, apply a visible multiplier (for example 1.25 times the loss) rather than switching definition. Keeping the slice also needs no code change.

---

## 2. Curator actions: direct calls or signed intents

**Question.** How does a curator move a sleeve's range?

**Evidence [W].**
- Arrakis: a manager role calls `rebalance` directly on a whitelisted, pausable vault, and executive rebalance is a manager call.
- Charm: a Cantina review of the alpha-vault contracts noted the manager's rebalance power as a low finding, acknowledged rather than fixed.
- Signed-message pitfalls (secondary sources, audit-contest style): missing nonce, missing deadline, domain separator without chain id and verifying contract, raw `ecrecover` with no zero-address check, signature malleability, and the need for ERC-1271 support for contract-wallet signers.

**Reading.** The safety of a curator action in Canary comes from the checks run after the fact (leak at the reference price, epoch leak cap, size cap, bond untouched), and those are identical for both options. Signatures add a second attack surface (every pitfall above) and extra code in a size-tight contract, in exchange for two conveniences: an offline curator and a third-party gas payer. Direct calls work natively with contract-wallet curators (multisigs, smart accounts) and need no relayer.

**Pick [P]: direct calls**, authorised by `msg.sender == sleeve.curator`. Add a signed path later behind the same checks only if a real need appears. The spec's wording about "intents" should change to "curator actions".

---

## 3. Fee parameters: immutable, or changeable by the incumbent

**Evidence.**
- Replay [M, `CANARY_RESEARCH_ROUND2.md` section 6, ETH/USDC 0.05%, two windows]: net gain over the base fee by alpha:

| Window | alpha 0.3 | alpha 0.5 | alpha 0.7 |
|---|---|---|---|
| falling | +0.34% | +0.66% | +0.95% |
| rising | -0.29% | -0.06% | +0.11% |

The ordering is the same in both regimes (higher alpha is better up to the tested maximum); only the size changes. The sweep by cap (ETH/USDC, ETH/USDT, 0.5%/1h feed) also rises monotonically: 20 bp: -0.01 / +0.77, 50 bp: +0.18 / +0.92, 100 bp: +0.37 / +1.05, no cap: +0.93 / +1.70.
- Morpho [W]: curator changes are timelocked (V1: 24 hours to 2 weeks, minimum one day hardcoded so users can leave), a guardian can veto a pending change, and a curator can permanently abdicate a power by setting its timelock to infinity. Fee-change timing in V2 is documented inconsistently (one page says immediate, others say timelocked), so I rely on V1 and the abdication feature.

**Reading.** Because the best setting does not depend on the regime in the data we have (it sits at the bound), there is little to gain from letting someone tune it later, and a changeable parameter is an owner power over depositors' fees. Two caveats: only one pool and two windows were tested, and the fee needs one real state change, shadow to live, because the policy ships last.

**Pick [P]: all numeric parameters immutable per deployment (base, alpha, cap, bounds), plus one asymmetric switch held by an admin address:** live to shadow takes effect immediately; shadow to live takes effect after a timelock of at least 24 hours (so depositors can exit in kind). That ratchets toward safety fast and toward risk slowly, and its blast radius is bounded by the immutable cap. Choose alpha after the shadow period; the data so far favours the upper end of its 0.7 bound. `[?]` the admin address is a single owner power; Morpho-style abdication (renouncing the switch once live is proven) can follow.

---

## 4. Shares: internal ledger or ERC-20

> **Revised:** after the shareless route was measured (`CANARY_LATE_FINDINGS.md` section 5), the pick is a **pooled internal ledger**, as in the prototype and the locked design. The ERC-20 pick below is withdrawn.

**Evidence.**
- Composability [W]: a transferable share token can be used as collateral, deposited into another vault, held in wallets, or paired in a pool without custom integration; non-transferable internal ledgers are used where transfers are deliberately restricted (a v4 DualPool hook and a Ripple vault design are examples). ERC-4626 and ERC-7575 describe the token; ERC-4626's single-asset `deposit` does not fit Canary's two-token deposit anyway.
- Size [M]: a minimal solmate ERC-20 with permit and mint/burn compiles to **2,694 bytes**; an internal mapping with the same mint/burn is **384 bytes**. The hook has 14.4 KB of room now, which later stages will use.

**Reading.** An internal ledger is invisible to wallets and explorers and cannot be moved or used elsewhere; the cost of ERC-20 is size, and size can be moved out of the hook.

**Pick [P]: ERC-20 shares in a separate token contract** whose `mint` and `burn` only the hook may call (in the spirit of ERC-7575). The hook keeps `totalSupply` and balances out of its own bytecode (about 0 extra bytes, plus a few external calls). Escrowed fee shares are simply held by the hook until they vest. The cost is one more deployed contract and a cold read of `totalSupply` per deposit.

---

## 5. Deposits in Degraded mode (and the exposure I found while checking)

> **Update:** `CANARY_LATE_FINDINGS.md` section 1 researches proportional deposits, which remove this exposure at its source and need no oracle. If accepted they replace the pick below; the pick below stays as the fallback.

**Evidence [W].** The standard response to a doubtful oracle is to stop minting new shares and leave exits open (Morpho's guidance for a bad market is to pause deposits by emptying the supply queue; withdrawals are not described as blocked). This is the pick the table already assumed.

**An exposure that exists in Normal mode too [M, proxy].** Deposits are priced at the reference price, which lags the market. The attacker picks the token mix to profit from either sign of the lag, so the extractable edge is about half the lag (delta 0.5). Over the three windows the market-versus-reference lag was: ETH median 12.3 bp, p90 33.3, p99 46.4, max 50.0; BTC median 9.9, p90 29.8, p99 44.8, max 50.0. So the edge is up to about 25 bp of the deposit, repeatable whenever the lag is high, and exit in kind is unpriced so nothing offsets it. A feed rebuilt with zero latency understates this.

What does not fix it:
- A guard on the **age** of the reference: even at age at most 1 minute the p99 lag is 37 bp and the max is 50 bp, because a feed posts at the moment of a move and the market keeps going.
- A guard on **pool spot against reference** works for 0.05% pools (X = 20 bp allows 72% to 79% of deposits and caps the lag at 25 bp) but not for 0.3% pools, where the pool price can sit 30 bp from the market on its own.

What works: **price the deposit conservatively, minting the smaller of the share counts priced at the reference and priced at the pool's own spot.** Edge per deposit, bp of the deposit:

| | Median | p90 | p99 | Max |
|---|---|---|---|---|
| Reference only (ETH) | 6.1 | 16.6 | 23.2 | 25.0 |
| Conservative, 0.05% pool (ETH) | 0.9 | 2.5 | 2.5 | 2.5 |
| Conservative, 0.30% pool (ETH) | 2.3 | 11.5 | 15.0 | 15.0 |
| BTC: reference only / 0.05% / 0.30% | 4.9 / 0.9 / 1.9 | 14.9 / 2.5 / 10.6 | 22.4 / 2.5 / 15.0 | 25.0 / 2.5 / 15.0 |

The residual is bounded by half the pool's fee tier. It works because the same-block-swap guard stops anyone moving the pool price in the same block before depositing.

**Pick [P]:** (a) block deposits in Degraded and Frozen, exits always open; (b) mint the smaller of reference-priced and spot-priced shares (one extra valuation pass at the pool's spot); (c) keep the same-block guard and the 200 bp spot-versus-reference sanity check; (d) an optional per-class entry fee, 0 for 0.05% pools and about 5 to 10 bp for 0.3% pools, `[?]` to be set with the budgets.

---

## 6. Budget amounts, incumbent budget, incumbent bond

**What can and cannot be researched.** Absolute amounts depend on the expected pool value `P`, a product outcome. What can be fixed is the formulas and the rates, from measured quantities.

**Measured inputs.**
- Gap-loss ceilings (section 1, twin-relative): candidate with a 0.05% of pool loss budget holds at most 0.54% to 0.59% of the pool for tight ranges and 4.4% for very wide; the incumbent with a 2% budget holds 21.5% to 23.7% for tight ranges, 38.2% at half-width 0.2, and 100% for wide.
- Cost of a rebalance [M]: conversion cost in the replay, APR points over 181 days. Active families (recentre, vol, rorder, trend): pooled median 5.1, p90 29.0, p99 43.5, which is 11.9 bp of the sleeve's value per day at p99; recentre p90 is 9.3 bp per day and vol p90 10.1 bp per day. Static families: median 1.1, p90 5.3, about 1.5 bp per day at p90. Protect families: about 0.2 bp per day.
- Fee-luck bound [M, spec item 3]: about $195 times the fee rate per $1M of NAV, so about $39 per $1M at a 20% fee rate (the prototype's test value). **The fee rate itself is not set anywhere in the spec** (it says "small and tunable"), `[?]`.

**Derived defaults [P].**
- **Leak limit** (value a sleeve may lose to its own actions at the reference price, per day): about twice the honest p99: **25 bp of the sleeve's value per day for an active mandate, 3 bp per day for a static or passive mandate.** The prototype's limits (1% and 2% per epoch, measured against vault NAV) are one to two orders of magnitude above honest cost.
- **Incumbent bond** = incumbent size x leak limit x n, with n = 7 days (the promotion window plus the demotion lock, in days):

| Pool value P | Tight active incumbent (21.5% of P, 25 bp/day) | Wide passive incumbent (100% of P, 3 bp/day) |
|---|---|---|
| $1M | $3.8k | $2.1k |
| $10M | $37.6k | $21k |
| $100M | $376k | $210k |

- **Budgets** (percent of the expected pool value, then fixed in token1): candidate loss budget 0.05% of P each (0.25% in total), incumbent loss budget 2% of P. At P = $1M that is $500 per candidate, $2,500 in total, $20k for the incumbent; at $10M, $5k / $25k / $200k; at $100M, $50k / $250k / $2M.
- **Candidate bond** `MIN_BOND` = the larger of a flat anti-spam floor (about $250, a judgement) and twice the fee-luck bound: $250 at $1M, about $780 at $10M, about $7.8k at $100M (at a 20% fee rate).

**Pick [P]:** adopt the formulas above; the owner supplies `P` (the expected pool value in 3 to 6 months), the fee rate, and the entry fee. Because caps are absolute they do not grow with the pool, so choose `P` for the near term and accept that capital above the caps sits in the reserve (the accepted cost of spec item 9).

---

## What remains open after this

- `P`, the fee rate `phi`, and the entry fee (product inputs).
- The admin address and who holds it (decision 3).
- The market proxy in section 5 uses a zero-latency rebuilt feed and an idealised pool-price model; the real feed lag and real pool prices need live data.
- The leak limit uses the replay's conversion cost as a proxy for rebalance cost; a measurement on the finished rebalance path should replace it.
