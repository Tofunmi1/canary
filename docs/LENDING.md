# Lending / APY: what the data says (screen run 2026-11-30)

Question: can a lending leg get the fund to ~10% APY?

Short answer: **not inside the current hook, and not from blue-chip stable lending at all.** The yield is
5–7% in a normal year, 10% only in tight markets or in short-history curated vaults, and the hook caps
money outside at 20% of book NAV, so a 10% lending leg is worth at most **+2% on the fund**.

Source: DefiLlama yields history, Ethereum mainnet, daily, pulled 2026-11-30. Full history per pool;
the 20-day Aave rates in `test/lab/data/raw/day*.json` agree (USDC supply 1.90–6.35%, borrow 3.03–7.44%).

## The screen

| venue (Ethereum, stables) | days | median APY | mean | p10 | p90 | days ≥10% |
|---|---|---|---|---|---|---|
| Aave v3 USDC | 1394 | 3.81% | 4.69% | 2.32% | 8.28% | 5.1% |
| Aave v3 USDT | 1387 | 3.60% | 4.42% | 2.15% | 7.40% | 4.3% |
| Compound v3 USDC | 1513 | 4.00% | 4.88% | 2.19% | 8.45% | 6.5% |
| Fluid USDC | 915 | 6.34% | 7.25% | 4.28% | 11.54% | 18.3% |
| Fluid USDT | 915 | 6.32% | 7.36% | 4.18% | 12.60% | 18.6% |
| Maple USDC | 491 | 5.12% | 5.91% | 4.56% | 9.08% | 0.0% |

A perfect best-of-venue rotator (1-day lag, switch only above 50 bp):

| window | median | mean | p90 | days ≥10% |
|---|---|---|---|---|
| full 2023-02 → 2026-11 | 6.14% | 6.81% | 12.11% | 15.4% |
| last 12 months | 5.22% | 5.74% | — | 4.4% |

So the recent regime is **~5.2% median**, and 10% is a ~4% of days event.

## Where 10% actually exists

Morpho curated vaults, today:

| vault | history | median | days ≥10% |
|---|---|---|---|
| FCUSDT | 77 d | 11.30% | 92% |
| ROXCUSDC | 77 d | 10.17% | 58% |
| RE7COUSDC | 11 d | 9.63% | 27% |
| M1USDC | 158 d | 7.52% | 2.5% |
| BBQUSDC | 364 d | 5.36% | 1.1% |

The 10%+ names are weeks old, reward-heavy, and depend on a curator's collateral and oracle choices.
That is a different risk bucket, not a better version of Aave.

## Leverage does not get there

In all 20 lab days, borrow > supply on both assets (USDC borrow 3.03–7.44% vs supply 1.90–6.35%;
WETH 1.91–5.00% vs 1.31–4.25%). Looping a stable is therefore **negative carry**:

```
net = L·supply − (L−1)·borrow,  L = 1/(1−ltv)   ->  net < supply whenever borrow > supply
```

There is no same-asset loop that adds yield; only cross-asset loops, which add price risk.

## The cap that decides it

`src/lib/Types.sol`: `OUTSIDE_SHARE = 0.2e18` — at most 20% of book NAV outside in vaults, at cost
(`LogicOutside._checkSize`). So:

| fund mix | fund APY |
|---|---|
| 100% blue-chip lending (not allowed) | ~5.2% |
| 20% lending @ 10% + 80% stable band @ 2% | ~3.6% |
| 20% lending @ 6% + 80% stable band @ 2% | ~2.8% |

To make lending the product you must raise `OUTSIDE_SHARE`, which is a timelocked parameter change and
turns the hook from an LP book into a credit book. That is a different product with a different tail.

## What to build, if anything

1. **`LendCarry` (satellite, honest).** Park idle sleeve cash in the best allowlisted receipt; switch only
   when the rate gap beats switch gas; withdraw before a session; keep the 20% cap. Expected +1–1.4% on
   fund NAV. This is a cash-management improvement, not a 10% product.
2. **Curated tier (aggressive).** A separate allowlist of Morpho curated vaults, capped per vault, with a
   withdrawal-liquidity probe and a max-exit-time. 10–11% today, curator risk, weeks of history. Only
   worth it if `OUTSIDE_SHARE` rises.
3. **Do not** count rewards as durable APY, and do not lever a stable.

## Falsifiers

- A 12-month window where the best-of rotator median is ≥10%.
- A curated vault with ≥12 months of history at ≥10% net of fees and no collateral change.
- Evidence that `OUTSIDE_SHARE` can rise without changing the product's risk class.
