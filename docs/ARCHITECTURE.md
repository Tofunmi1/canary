# Architecture (session design 2026-11-29, updated 2026-12-02)

Nothing here is audited. The newest work may not be committed (check `git status`). The previous design (claim kernel,
mandates, plan executors, strategy contracts) was dropped; see the history before the session design.

## Contracts

```
CanaryHook        front: flags 0xE0 (beforeSwap + afterSwap + beforeDonate), dynamic fee, automatic runs, router, views
  LogicBooks      bootstrap, proportional deposit, in kind exit, refill, createBook
  LogicSleeves    openSleeve, fund, release, bonds, deleverage, and the SESSION (run, lp, swap)
  LogicScore      poke, stop, close, releaseVested, the yardstick, fees and clawback
  LogicOutside    money outside the pool: approve receipts, lend, redeem
periphery/wrappers  pair receipts: V3RangeShares (a uniswap v3 range), AaveLoopShares (short OR leveraged long)
CanaryBase        storage and everything shared: one fee route, one settle, valuation, stress cap, benchmark, oracle
periphery/GenericStrategy one configurable strategy for the common families (script/lib/StrategyPresets.sol)
periphery/BatchStrategy   optional: runs a list of moves for the sleeve's curator. neither is part of the core
```
The whole outside surface is `interfaces/ICanary.sol`.

## Swap measurements

For Canary's configured pool, `beforeSwap` saves the starting price, tick, active liquidity and input-side LP fee
growth in `TransientSwapFrame`. `afterSwap` consumes the frame and emits `SwapMeasured` after the PoolManager's
`Swap` event and before any automatic sleeve run. Swaps made by the hook itself skip these v4 callbacks, so they
aren't measured by this event. The frame leaves no permanent storage.

The event reports the actual change in global fee growth (Q128.128 per unit of liquidity in the input token), not
total swap fees or the fees earned by a particular range. Splitting fees across a band needs tick and liquidity
history. This is telemetry only: it doesn't feed admission, scoring, or payouts.
In the matched `DynFeeTest.test_shadowOnlyRecords` fixture, it added 9,843 gas (183,442 → 193,285).

## The session (how any strategy is expressed)

A sleeve names a **strategy contract**. Anyone may call `hook.run(id, data)`. The hook opens the PoolManager,
calls `strategy.onSession(id, caller, data)`, and while it runs the strategy may call, in any order and as often as
it likes:

| call | does |
|---|---|
| `hook.lp(lo, hi, dL)` | add, remove or (dL = 0) collect on a range. at most 6 ranges held |
| `hook.swap(zeroForOne, amount, limit)` | trade in the pool |
| `hook.inventory()` | what the sleeve has to work with right now (may be negative mid session) |
| `hook.positionLimit()` | what the positions are worth now and the most they may be worth at the end |

Checked **only** these:
1. every `lp`/`swap`: pool within `sessionDev` of the feed (and again at the end)
2. the manager owes the hook exactly what the hook's own calls produced, to the wei (stops `settleFor` gifts)
3. final idle is not negative: the sleeve spent only what it owns
4. value given away is inside one `leak` budget per epoch, shared by all sessions
5. final positions fit the stress cap

While a session runs every other state changing entry point is locked and `sleeveValue`/`bookNav` revert.
**A strategy must check `msg.sender == hook` and decide which `caller` it listens to.** Anyone can start a session.

Not covered by 4: a strategy (or anyone) pushing the pool within the band in a separate step and trading the sleeve
against it. The leak budget bounds it (the prototype measured up to 0.057% per session near a 0.8% push).

## Automatic runs (a swap runs a sleeve's session)

Off unless the curator calls `setAuto(id, triggerTicks, cooldown)` AND the admin has `allowAuto(strategy)`. In
`afterSwap` (the trade is already priced) ONE candidate is looked at, `autoIds[block.number % count]`, with no
searching: with several rules on, they take turns by block, so a due sleeve may wait for its block (and for a swap in
it). If due it runs through `autoRun`: the SAME session and checks
as `run`, capped at 900k gas, in a delegatecall whose failure is ignored. The strategy sees `caller == hook`.
Due = pool moved `trigger` ticks since the last run that worked, and `cooldown` since the last try.

Why approval and extra checks: the manager is open and belongs to the swapper, so a strategy can reach it. A run is
rolled back if the number of open balances changed, the swapper's own pool token balances changed, or a payment is
left half open. **Not covered:** a gift into a third account's, or a third currency's, already open balance (it would
make that swapper's whole transaction fail, at the gift giver's expense). Approval is the protection there.

Skipped, without using the turn: a router that has `sync`ed and not settled; too little gas for the cap plus 120k.

**The catch (measured before swap telemetry, `Auto.t.sol`):** a swap succeeds with about 152k gas; the run only
happens from about 1.22M.
Gas estimation looks for the least gas that doesnt fail, and a skipped run doesnt fail, so **a swap sent with its
estimated gas will not trigger a run**, with or without the usual buffer. `run()` by a keeper stays the dependable
way. The alternative (revert when due and short of gas) would make some swaps fail and make every triggering swapper
pay; not built.

| swap in the test pool | gas |
|---|---|
| automatic runs all off | 150,613 |
| on, not due | 170,565 |
| runs a one range move | 721,300 |
| run fails at its very end | 658,314 |

GenericStrategy works with it, usually on a LATER swap than the one that moved the price, because the feed hasnt
caught up during that one. Volatility strategies still need a keeper calling `sample`.

## Money outside the pool (sleeves hold receipt tokens), `LogicOutside`

`allowReceipt(receipt, open)` (admin, at most 8 ever, never removed). Two kinds:
* any **ERC-4626** whose asset is a pool token, as it is
* a **pair receipt** (`IPair`): takes both pool tokens, gives both back, same `redeem` shape. Another pool, a borrow or
  anything else gets in by being wrapped as one. In `periphery/wrappers/`: `V3RangeShares` (a Uniswap v3 range),
  `AaveLoopShares` (deposit one token on Aave, borrow the other, sell it back; which is the collateral decides short or
  leveraged long; flash taken from the v4 manager to open and close)

A sleeve `lend(id, receipt, max0, max1, minShares)`s from idle into ONE receipt and holds its shares. **It is never
asked what shares are worth.** Only the tokens that went in are stored (`cost0`, `cost1`), counted by balance.
**`lend` and `redeemOutside` may be called by the curator or by the sleeve's own strategy contract**, so a strategy
can chain redeem, `run`, lend in one transaction. Not from inside a session, so not from an automatic run.
"Back with more / less than cost" below compares both tokens together at the feed price.

Delayed protocols dont fit and must not be approved: `docs/DELAYED.md`. (A receipt whose `redeem` simply REVERTS
until it is ready does fit: nothing is taken until it pays. The problem is only a protocol that takes shares and pays
later.)

### Options and capped futures: `PayoffShares`
One series = one payoff of ETH/USD at one date: a straight line between up to 6 (price, payout) points, 0 to 1 unit of
USDC per share. That one shape gives call and put spreads, capped long and capped short futures, "big move" and condor
payoffs. One seller per series locks a WHOLE unit behind every share: no margin, no liquidation. The seller names the
ask; the buyer protects themselves with `minShares`. No sales in the last hour. `settle(round)` accepts only the first
feed round at or after expiry (checked on the real Chainlink proxy, where it came 42 minutes after); `settleLate` uses
the latest price after 7 days.

**Not** a perpetual (no funding; roll series for ongoing exposure), **not** closable or exercisable early, payout
capped, and it needs a SELLER willing to quote: there is none built in. In Canary: redeem reverts until settled (so
the sleeve is stuck in it until then, and its wealth cant rise), exits hand over shares, a newcomer must buy the same
series (impossible after sales close, so deposits wait for the money to come home; only the curator or strategy can
redeem a LIVE sleeve's shares). A premium that expires worthless is a full loss: in the test, wealth fell about 6%.
`retireReceipt` frees one of the 8 slots once nobody is owed a series' shares.

#### Scoring money that is outside (`setScoring`, OFF by default)
Per receipt, admin, only while nobody holds its shares. Off = the table below (cost only, wealth cant rise). On:
* **mark by trial redemption**: `refreshMarks` redeems the sleeve's shares for real, reads the tokens, reverts. Done in
  `lend`, `poke`, `stop`, `close`, before the manager is unlocked, 1.2M gas each, and the call refuses to run with less
  (a poker cant starve it). If the trial fails, the old mark stays and wealth cant rise. `lend` refuses if the first
  trial fails.
* the mark is part of the sleeve's value; its exposure is the token0 returned, or what the receipt `reports`
  (`IExposure`, needed for borrows). Negative exposure nets against the pool side, so **a hedge scores as a hedge**.
* **hurdle**: a yearly rate on the mark, added to `carry`, so it has to be beaten.
* **yardstick**: money outside is NOT held against the pool ranges. Of the capital at work at the epoch open, only the
  pool part is (`openShare`). Without that, anything sitting still beat the ranges whenever price moved: a test
  doubled a parked sleeve's wealth in one epoch. Pure pool sleeves score exactly as before.
* lend, redeem: no rebase, no shortfall charge, no surplus to the book. It is all the sleeve's pnl. Size limits still
  use cost.

Trust and gaps: a reporting receipt is believed about its exposure (it already holds the money). A mark is only as
good as the redeem: wrappers that trade or add liquidity must refuse out of band (`V3RangeShares` now does on redeem
too). Inside the 1% band a poker can still tilt a mark (earlier measurement: Aave short about +-34 bp). Anyone can
raise a 4626 share's value by donating to it, at their own cost. The session leak budget is a share of `v0`, which now
includes marks. One real position cost 1.0 to 1.3M gas of a poke; five could be several million.

| unscored receipts (default) | rule |
|---|---|
| score | lending and bringing back at cost are flows, like release: neither gain nor loss |
| while money is out | wealth can fall, cant rise (so no new fee) |
| back with more than cost | the sleeve gets cost, the surplus is the book's |
| back with less | charged AT ONCE: its own wealth step, weight = loan value / what wealth allows; off the fee record, clawed at the next scoring or at close |
| size | cost counts as held for the sleeve's wealth cap; at most 20% of a book outside; `bookNav` and the stress cap leave it out |
| exit | the leaver is handed their fraction of the SHARES. the vault is not called |
| deposit | the newcomer brings their fraction of the shares (rounded up). `max0/max1` dont cover shares |
| close | never waits for the vault: shares stay with the book (`parked`), unvested fees are forfeited, anyone can `redeemParked` later |

**Trust:** admission is the safety. A vault whose shares can be gated, frozen or blacklisted would block exits (some
Morpho V2 vaults support share transfer gates). A vault is external code the hook calls with an allowance.

**Limits:** parked shares dont count toward the 20%. `bookNav` understates a book while money is out, so unit value
seen on chain is lower than the truth. A depositor must get receipt shares before joining a book that has money out.
**Real protocols, whole hook on a mainnet fork** (`test/integrations/CanaryFork.t.sol`, block 26,089,600): the Aave,
Fluid and Euler vaults, the v3 wrapper, the Aave short and the Aave leveraged long: lend, score, join, leave, close,
redeem parked, last depositor out, and for the wrappers a pushed market (wrapper refuses, exit works). The wrappers
are unaudited periphery. Aave liquidation was never exercised, and on the newest blocks Aave doesnt lend against new
USDC at all.

## Books

Every book is the same kind of thing (reserve position, units, escrow, cash, fee pile). Book 0 exists from the start,
`createBook` is admin only, at most 4. Cash is tracked explicitly. The hook's balance must always cover
`bonds + sum of book cash + sum of sleeve idle`.

* all fees go through `_routeFees(book, fees)`
* every unlock ends in one `_flush()` that squares the hook's delta with the manager
* sleeve ids are never reused, so tranches, debt and bonds can never reach a later sleeve
* deposit/exit take the same fraction of cash, reserve, and every sleeve's ranges and idle, and need no oracle

## Admission: the participation margin (`LogicSleeves`, `src/lib/Margin.sol`)

Before any of the scoring below can happen, the pool has to be a place where providing can pay at all. `openSleeve`
refuses while `marginS2() > marginMaxS2` (`Config`, default `s^2 <= 1`).

```
s^2 = sum(dtick^2) * ln(1.0001)^2  /  (4 * sum(feeNorm))
feeNorm = (token1 fees per unit active liquidity) / sqrt(q)
```

Belokon & Berezovskiy (arXiv:2610.28863) Eq. (34): `sigma_c^2 = 4 * fees / (sqrt(q) * L)`, so `s < 1` means fees cover
the loss at every width and `s >= 1` means no width pays. Every input is the pool's own: fee growth globals, active
liquidity, tick. Nothing is fitted, nothing is reported by anyone.

* **One sample per bar** (`marginBar`, default 1 hour), eight bars in a ring, packed as `tick << 232 | feeNorm` so a
  sample is one `sstore`.
* **A swap takes the sample** (`CanaryHook.afterSwap`, gas-capped, its failure cannot fail the swap), and anyone may
  call `observe()`. A run also samples, so a busy venue keeps its window fresh without a keeper.
* **No reading is not permission.** Fewer than four bars reverts `NoMargin`; a reading above the stop reverts
  `TooVolatile(s2, max)`. `marginMaxS2 = 0` turns the rule off.
* **The fee term is summed per bar**, never reconstructed from window totals: a ratio of aggregates biases it by up to
  2x (paper Sec. 5.1).
* **Admission only.** An open sleeve is not closed by a later reading; the leak budget, the crash cap and `stop` govern
  it. There is no hysteresis, so a true `s` near 1 flaps across the stop by design of the measurement, not by accident.
* The app reads the same number (`marginS2()`) and says **why** a strategy may or may not open. Local chain bar is five
  minutes because its whole market is two hours.

## Scoring

Per epoch (poke to poke), per sleeve, `x` is the **WORSE of two** (`LogicScore._excess`): `h - yard` (beat the
typical pool ranges) and `h` (and still made money; losing less than the pool earns nothing). `h` = return with the
sleeve's own token0 exposure taken out. `x` drives wealth, `stop` and the fee.

**The longer limit** (`_keepsUp`, approved 2026-11-18): the sleeve's REAL return minus full range's, price moves left
in, summed over time. If it trails by more than `behindPerYear` (2% a year) for the time the sum covers, a positive `x`
becomes 0: no growth, no fee. Losses always count. The current epoch is added before judging.

* **Time, not epochs.** Epochs last as long as pokes make them, so both settings are in time: a yearly rate and
  `behindWindow` in seconds (30 days). `type(uint256).max` as the rate switches the limit off.
* **A fading sum, not a sharp window**: after an epoch of `dt`, older results keep `window / (window + dt)`. Two slots
  per sleeve. One 30 day epoch leaves half of an old loss, many short ones about 37%.
* **One adaptation:** as approved it gated *promotion*. This version has no promotion, so it gates *growth*.
* **Strict early on**: the allowance grows with the time covered, so a young sleeve has almost no room.
* **It holds back gains, nothing more.** Losses inside the stress cap still happen. A sleeve that holds less token0 than
  full range falls behind when token0 rises, so market neutral strategies will be blocked in rallies.
* Closing and opening a new sleeve resets it, together with the wealth earned.

**Yardstick** (changed 2026-12-01): full range alone, from the price the epoch opened at, price direction taken out. The score is
`x = min(h - h_full, max(h, 0))`: a gain counts only as far as the strategy beat the reserve AND made money. The old
average with three narrower ranges is gone (tests: `test/evidence/PREREG.md`, `test/ReserveScore.t.sol`). Cost: a held
mix of narrower ranges that beats the reserve in a friendly market now grows with no management (`Flaws.t.sol`).

A sleeve that opened or was stopped mid epoch is `fresh`: not scored until its next full epoch.

Wealth: clipped, capital coupled step (`lib/Wealth.sol`), with `c` fixed when the epoch opens from the positions
actually at work. Caps are shares of the sleeve's own book: holdings <= `w0 * W` of book NAV, and positions are also
limited so a 20% gap loses at most `stressShare` of the book. That second limit is usually the binding one for a tight
range: at +-1.2% it cuts a 1% allowance to roughly 60% of it (`test/PositionCap.t.sol`). `positionLimit()` reports it
from inside a session only; **`positionCap(id)`** reports the same pair at rest, for a page or a depositor, with a
third `ok` flag that is false while the feed is unusable (so a bad price is never read as "no cap").

`close` scores the unfinished epoch first whenever there is a usable price. `release` cannot shrink a scored sleeve
below 1% of itself. Fund/release/deposit/exit rescale the baseline so flows are never a gain or a loss.

Fees: high water mark on dollar excess, minted as units into a vesting escrow. Drawdown: burn unvested, then seize
released units from the curator's ledger, the rest is token1 debt paid from later fees or from the bond at close.

**The lease** (2026-12-02, additive). A curator can put up a bond to rent a sleeve. Two things were owed on close and
only one was paid:
* `debt` — cash the sleeve took from the book. Already settled.
* **`cumG`** — the sleeve's accruals measured against the bond rather than against a zero baseline. `_accrueFee` now
  always does `s.cumG += Score.dollarGain(s.v0, x)` before the `FEE_PHI == 0` early return, so the running gain is kept
  even when no fee is charged. On `_doClose`, if `cumG < 0` the bond absorbs the loss and the rest is written off.
  `LeaseSettled(sleeve, cumG, fromBond, forgiven)` is emitted either way, so a shortfall is a public number and never a
  silent hole. A shortfall larger than the bond is **forgiven, not hidden** — the book's loss is visible in the event.
* Tests: `test/Lease.t.sol` (4), covering gain, loss inside the bond, loss beyond the bond, and the zero-fee path.

Modes, dynamic fee (direction aware, shadow first) and poke pacing are unchanged.

## Losses
Two rules, one for the money and one for the record. `test/RepeatedLoss.t.sol`, `test/IdleLoss.t.sol`.
* **Money:** a book loses at most `runLossPerDay` (0.005% in the preset) to its sleeves' runs. It refills with time and
  belongs to the book, so closing, reopening, topping up or new strategy code dont reset it. A run that swaps or adds
  to a position is refused once its used up (`RunLossLimit`). A run that only takes positions out never is.
* **Record:** a good score still counts by `c`, what was in the pool when the period opened. A bad score counts by the
  most that was in the pool after any run, and money given away in runs counts in full. Whichever is lower, so a step
  is never higher than before.
* **Not covered:** losses are measured at the price feed, so a trade at a price the feed hasnt caught up with can lose
  more than gets counted. One sleeve can use up the whole books day, after which the others can only get out. Before a
  sleeves first check (and after `stop`) only the money rule applies. Releasing most of a sleeve and earning the small
  rest back before the check avoids the record rule. Ordinary price losses and vault losses are outside both rules.
* **Measured** on three recorded days, three strategies: no run refused. End of day records were 0.2% to 5% lower than
  under the old rule, except Recentre on Aug 19 which went to 0 (0.06 under the old rule).

## Not in this version
* **delayed protocols, true perpetuals, early exercise, swap time liquidity** (see "Money outside the pool" for what
  outside IS supported, including minimal options / capped futures, and docs/DELAYED.md)
* a score for outside positions exists now but is opt in per receipt (see "Scoring money that is outside")
* **curator to curator clearing** (removed: one sleeve per session)
* **incumbent promotion** (left out of this version)
* the four strategy contracts and the second pool adapter (written for the old interfaces, in the snapshot)

## Known weak spots
* **OPEN, most serious: the score does not separate skill from passive** (`test/compare/RESULTS.md`; re-tested
  2026-12-01 with rules written first, `test/evidence/PREREG.md`: the old rule fails 4 of 10. "reserve, paid",
  x = min(h - h_full, max(h, 0)), passes all 10 with caveats written there, and **is in the contract since
  2026-12-01**). Under the old rule, a manager ahead of full range in 79/79 periods ended at wealth 0.009. The score is
  against a price-hedged zero and full range alone; depositors compare with full range.
0. **Fixed 2026-12-01: losing without the record falling** (see "Losses" below). Still true: a sleeve that never holds
   positions and never loses stays at 1% for ever. A record at 0 stays there, closing and reopening starts at 1% again.
1. **One passive range can still earn**, now only in epochs where it also made money hedged, and while it keeps up with
   full range. Any width that beats full range in a friendly market grows. (Numbers below
   are from BEFORE these two checks, not re measured.) On real price paths never-moved ranges won 15/64, 33/106, 42/75 and 6/78 of winning windows (four
   settings), though their mean excess was negative in all. Only the exact quarter mix is guaranteed to score level.
2. **Not yet separable from skill.** Active strategies' results change sign with how rich fees are. A measured but
   unbuilt fix for point 1 is in YARDSTICK_LAB.md section 5 (old research folder, in git: `8414e3a`).
3. Native ETH is not supported. USDT style (no return value) transfers are handled; fee on transfer and rebasing
   tokens are not.
4. Unvested fee units keep vesting after a sleeve closes; nothing claws them back once it stops being scored.
5. Yardstick ticks accumulate as the price drifts; every initialised tick a swap crosses costs the swapper gas.
6. `LogicScore` has the least size headroom.
7. No fork test, no static analysis, no external review, the deploy script has not been run.
