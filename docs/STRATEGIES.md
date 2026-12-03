# Strategies: what runs, what mechanics, what next (saved 2026-11-30)

## What we can run now
These work **inside the Canary hook**:

| Type | What it does |
|---|---|
| **Ready-made settings** (`GenericStrategy`, 10 presets) | Fixed range; moving range; width based on price swings; moving without swaps; one-sided; flipping orders; stacked ranges; keeping more of one token; following a slower average; withdrawing when prices move sharply |
| **Manual** (`BatchStrategy`) | The manager sends a list of liquidity and swap actions |
| **Your own contract** | Combine liquidity changes and swaps with your own rules |
| **Automatic runs** | A swap can run an approved strategy, but only with enough extra gas. Normal gas estimates usually won't trigger it |
| **Outside positions** | Lending vaults, another Uniswap v3 position, Aave borrowing for a short or larger long position, and limited option-like payoffs |

**Limits:** up to 6 ranges and 1 outside position per sleeve; at most 20% of a fund can be outside, counted at cost.
Outside actions happen separately from the pool trading session. By default, trust **can't rise** while money is
outside. I haven't rerun the real-protocol tests since the latest contract changes.

Some files in `test/lab/strategies/`, including just-in-time liquidity, custom quoting and the futures-style or
borrowing strategies, run **only in the separate lab**. They aren't ready to run in Canary.

## Uniswap v3-style mechanics we use
Canary runs on v4, but uses these:

| Mechanic | Why it matters |
|---|---|
| **Several price ranges** | Strategies can stack liquidity or place it on one side |
| **One-sided ranges** | Like resting orders, but they **can reverse** if the price returns before removal |
| **Fees tracked within each range** | Works out what each sleeve earned |
| **Fee tracking for comparison ranges** | Compares results without putting the same amount of money into those ranges; each keeps a tiny position |
| **Range value calculations** | Values positions at the outside feed price, reducing reliance on a pushed pool price |
| **Price-shock calculation** | Limits positions based on how they behave after a 20% price jump |
| **Swap price limits** | Controls how far a trade can move the price |

Separate position IDs, delayed token settlement during a session and the changing swap fee are **v4 features**. The
current strategies I checked **don't scan nearby liquidity tick by tick**.

## The advanced strategy I'd build: Adaptive Market Maker
It would quote on both sides and change its positions with the market:

1. **Adjust width:** go wider when prices swing more.
2. **Balance holdings:** if it holds too much of one token, make selling that token more attractive.
3. **Use 5 ranges:** three layers of liquidity, plus a one-sided range on each side.
4. **Read nearby liquidity:** scan active price points to see where there's more or less competition. This can be
   manipulated, so it would only influence placement within fixed limits.
5. **Change behaviour:** normal, defensive after sharp moves, or withdrawn.
6. **Limit swaps:** mainly rebalance through resting liquidity; swap only when badly unbalanced, with a price limit
   based on the outside feed.
7. **Respect Canary's limits:** shrink positions when its allowance falls.

I expect this can be a **separate strategy contract without changing Canary's core**. I'd add one Foundry example
showing its ranges before and after calm trading, a one-sided move and a sharp price jump, with tests for each
behaviour. I'd leave outside lending out of the first version.

This would demonstrate **advanced behaviour, not proven profit**. The known scoring weaknesses would remain.

**Should I build this version?** If you meant a strategy based on borrowing, futures-style positions or reacting to
individual trades, tell me; those need a different design.

---

# Built: `AdaptiveMarketMaker` (2026-11-30, added after the text above)

`src/periphery/AdaptiveMarketMaker.sol`, no core contract changed.
Run: `forge test --match-contract AdaptiveMMExample -vv` (`test/examples/AdaptiveMM.t.sol`)

| part | how it works |
|---|---|
| volatility | fading variance of FEED ticks weighed by time; core half width = 1.5 x the typical 1 hour move, held in 120..600 ticks |
| regimes | calm; defensive (typical move >= 150 ticks, or after a jump); out (a 300+ tick jump between samples: everything pulled for 30 min, defensive until 3 h after) |
| inventory lean | the centre moves against what it holds too much of, at most half the half width; the order on the unwanted side sits closer |
| five ranges | core, middle (3x), tail (9x), one sell order above, one buy order below. defensive drops the core |
| depth | walks the tick bitmap both ways adding `liquidityNet` (at most 24 crossings a side); stretches the middle layer toward the thinner side, at most 25% |
| swap | only past a 60% lean, half of the excess, limit 50 ticks from the feed |
| guards | wont quote a pool more than 40 ticks from the feed; sell orders never start below the feed, buy orders never end above it; anyone may trigger, the rules decide |
| Canary limits | shrinks all ranges evenly to `positionLimit` |

**What the example showed**
* in a calm market about **a third of the sleeve sits idle** (3.28 of about 9.1): the stress cap, not the strategy.
  with a lean, over half.
* idle money never trades through an order, so the lean levels off near 63%: a 70% swap trigger never fired.
* a session costs **1.34 to 1.63M gas** (`--isolate`, after the core stopped re-walking ranges; 1.53 to 1.82M before), over the 900k cap for automatic runs: it needs a keeper calling `sample` and
  `run`.
* 40 random markets of 40 steps: no run was ever refused for breaking a Canary limit, only by the strategys own
  rules (nothing to do, pool away).
* depth reading checked against hand sums, across several bitmap words.

**Not shown:** that it earns anything. The market is made up and it has not been run on recorded days. The defaults
are first guesses, none tuned. The depth reading can be moved by anyone adding liquidity; the 25% bound limits what
that does. One sided orders reverse if price comes back before they are pulled.

---

## The one that made money: StableBand
`src/periphery/StableBand.sol`, written up in `docs/STABLE_BAND.md`. One static band on a pegged pair, opened once,
never re-centred, pulled when the pool lies and stopped when the feed walks. It is the only shape in the replay that
cleared every gate: **+1.5 to +2.2 points a year over full range** on USDC/USDT, both fee tiers, both halves, zero
moves (a 50 bp stop would never have fired). At $1M that is about 2% APR, under cash, and it stops paying above
roughly $10M. A depeg is the tail and the stop cannot cap a gap. Because the score's range-matched twin is the same band, it earns no fee:
it belongs in the pool's configured baseline, not in a sleeve. The contract is here so that band can be run
directly and its guards are tested.

The same contract also runs a **wide band** (+-20%) on WBTC/USDC 0.3%: hedged +6.9% / +4.3% across the falling
and rising windows, unhedged excess +8.7 / +0.3 points (not significant). It is the only non-stable shape that keeps its sign in
both regimes, but the depositor is holding BTC, not dollars. See `docs/WIDE_BAND.md`.
