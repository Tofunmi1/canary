# Frontend: how each page should look

Design notes. **Built 2026-12-01, with a different layout from the map below:** `/` (depositor: deposit, withdraw),
`/strategies`, `/strategy/<id>`, `/manage` (with `/manage/new`), and `/house` for test controls and `/house/days` for the
replay. "Your account" became the depositor's fund page plus Manage. There is no How it works page; the main risks are on
the fund page. Decided: depositors invest in the whole fund, not a chosen strategy. See `RUN.md`. All numbers in the sketches are made up.
Page map agreed 2026-12-01.

## The starting share belongs to the fund, not the design
No page, label or axis hard-codes 1%. The pages read the fund's limits and show them. Where a sketch below says 1% or
2%, it is an example.

Today (contracts): `w0` (1% in the deploy preset) is one deployment setting, fixed, the same for every fund in the
hook. A manager may open a strategy with less.

Proposal, not approved: each fund gets its own limits when it is created, fixed after that so depositors know the
terms. Three go together:

| Limit | Today | Why it can't be left out |
|---|---|---|
| Starting share | `w0`, 1% | the thing being chosen |
| Largest share a record can reach | `w0` x `mCap` (50) = 50% | kept as a multiple, a 5% start would allow 250% |
| Crash budget: most one strategy's pool positions may lose in a 20% price gap, as a share of the fund | `stressShare`, 0.05% | it caps money **in the pool**, whatever the record says |

What today's crash budget allows in the pool, **calculated** from the `_gapLoss` formula with the price at the centre
of one even range (not measured on chain):

| Range, each side | Most in the pool |
|---|---|
| about 1.2% | 0.54% of the fund |
| about 6% | 0.61% |
| about 18% | 0.88% |
| about 60% | 3.14% |

Tested 2026-12-01 (temporary test, removed; test settings with `w0` changed, range about 1.2% each side): 3%, 4% and
10% starts all open today. With the current crash budget only 0.54% of the fund could go in the pool each time. With it
raised to 0.29%, 0.39% and 0.97%, all of the strategy's money fitted. That is one strategy; five slots can each use
their budget, and five 4% starts are 20% of the fund.

So a narrow strategy can't have even 1% in the pool, however good its record. Raising only the starting share mostly
adds idle money, and slows the record, because a check counts by how much of the allowance was in the pool. The pages
must show both limits. A bigger share also makes the repeated-loss problem below bigger: fix that first.

## Rules for every page

**Look.** Same two places as the replay (`app/src/styles.css`): the yellow **surface** (`#ffd21f`, ink `#142428`) holds
the page's one-sentence answer and its main button. The slate **underground** (`#142428`, text `#eef3ef`) holds the
detail. Archivo, tabular numbers.
- One main button per screen. Others are quieter.
- No rows of stat boxes, no card grid, no "coming soon" tabs, no dead buttons.
- Five slots are told apart by **number and name**. Colour only marks the selected one.
- No APY and no ranking. A fund this young would make either one misleading.

**Words.** strategy, manager, check, record, safety deposit, fund share. Not sleeve, curator, poke, W, bond, unit.

**Two levels of detail at most.** What most people need is on the page. Transactions, ticks and raw settings are one
click down.

**Every transaction** goes through the same panel:
1. *Review:* what moves, from where to where, what could stop it. Simulate first. If it would fail, say why and don't
   offer to sign.
2. *Wallet:* "Confirm in your wallet". Rejected = "Nothing was sent."
3. *Pending:* transaction hash. Handle replaced and cancelled, not only success and failure.
4. *Done:* what changed ("May hold: 1.00% → 0.91%"), what happens next and when.

Approving a token and the action itself show as two named steps, not two surprise wallet pop-ups.

**Empty and loading.** Never a blank box or "no data" while still loading. An empty area says what it's for and has
the button that fills it.

**Phone.** One column. The shaft becomes five rows with a horizontal depth bar. Same words, same buttons.

---

## 1. Fund `/`

Question it answers: what is in the fund, and what are its strategies doing?

```
┌ surface ───────────────────────────────────────────────────┐
│ CANARY                    Fund  Account  How  Past  [Connect]
│ 3 strategies are using 2.4% of a $1,002,300 fund.          │
│ Last check 14 min ago. A new one can run.   [ Run check ]  │
├ underground ───────────────────────────────────────────────┤
│  0% ═══════════════ ground ═══════════════════════════════ │
│  1% ┄┄┄┄┄┄┄┄┄┄ this fund's starting share ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄ │
│        [1]         [2]         [3]        [4]       [5]    │
│      0.82% ▣     1.10% ▣     1.00% ▣    + Send    + empty  │
│      Adaptive    Recentre    Passive    one in             │
│      moved 3m    check 14m   waiting                       │
│  2% ────────────────────────────────────────────────────── │
├────────────────────────────────────────────────────────────┤
│ Your money  $0                [ Add money ]  Withdraw      │
│ Closed strategies (2)                                  ▸   │
└────────────────────────────────────────────────────────────┘
```
- Depth = what the strategy's record allows, as a share of the fund. The axis grows to fit the deepest one.
- The surface also states the fund's three limits in one line.
- Each cage: number, name, depth, one latest event. The whole cage opens the Strategy page.
- Only the first empty slot says "Send one in".
- Banner on the surface when price protection is on, in plain words:
  - *Reduced:* "Price protection is on. You can add or withdraw. Strategies can't be opened, funded or run. Checks
    can lower records but not raise them."
  - *Frozen:* "Price feed unusable. You can still add or withdraw. Nothing is scored."
- States: loading, empty fund (offers the first deposit, which sets the starting token mix), 0 strategies, full.

## 2. Strategy `/strategy/:id`

Question: what has it done, and why did its limit change?

```
┌ surface ───────────────────────────────────────────────────┐
│ ‹ Fund    [1] Adaptive, run by 0x12…9f                     │
│ It may hold 0.91% of the fund. The last check lowered it.  │
│                                  [ Ask it to act ]         │
├ underground ───────────────────────────────────────────────┤
│ May hold $9,100   Holds $8,950   In the pool $7,900        │
│ Pool limit now: set by its record / by the crash limit     │
├────────────────────────────────────────────────────────────┤
│  price with its ranges as bands, a marker for each move    │
│  record underneath, same time axis, own scale              │
├────────────────────────────────────────────────────────────┤
│ [All] [Strategy moves] [Checks] [Manager] [Protection]     │
│ 12:41  Moved its ranges: removed 5, added 5, swapped   ▸   │
│ 12:30  Check: may hold 1.00% → 0.91%                   ▸   │
│ 11:12  Withdrawal made positions smaller (not a move)  ▸   │
├────────────────────────────────────────────────────────────┤
│ Setup ▸   Code history ▸   Safety deposit and fees ▸       │
│ Manager controls (only for its manager)                    │
└────────────────────────────────────────────────────────────┘
```
- Order: answer, current limits, chart, timeline, then details.
- Opening a move: ranges before and after, swap amounts, who triggered it, value before and after, transaction.
- Opening a check: score, how much of the allowance was at work when the period began, limit before and after.
- Code changes show as a **warning line** in the timeline and at the top: "Code changed on 12 Nov. The record before
  that was earned by different code."
- Statuses: *waiting to start* (shows next step), *being scored*, *closed* (no live limits, history stays,
  collect links to Account).
- Manager controls: add money, return money, settings, change code, add to safety deposit, close. Close is last,
  separate, and its review says: unfinished period is scored first, what happens to fees, deposit unlocks after the
  notice period.
- Protective actions appear only when they would succeed: "Score it now" (`stop`, large loss) and "Remove its
  positions" (`deleverage`, price protection on).

## 3. New strategy `/new`

```
┌ surface ───────────────────────────────────────────────────┐
│ Send a strategy in.  In this fund it may start with 1%.    │
├────────────────────────────────────────────────────────────┤
│ ● Choose   ○ Open   ○ Set up   ○ Place   ○ Start record    │
├──────────────────────────────┬─────────────────────────────┤
│ the current step only        │ its cage, as it will look   │
│                              │ fills in as steps are done  │
│        [ Continue to Open ]  │                             │
└──────────────────────────────┴─────────────────────────────┘
```
- Buttons name the next step. Leaving is safe: what's done is on chain, so the page resumes at the right step.
- **Choose:** approved strategies, each with what it does, when it moves, whether it swaps, what can go wrong.
- **Open:** amount (capped), safety deposit. Review screen lists amount, deposit, who may run it, fee terms, with a
  change link for each. States plainly: the money is the fund's, the deposit does **not** cover trading losses.
- **Set up:** suggested settings filled in. Raw settings behind one click.
- **Place:** simulate, show the ranges it would create, then sign.
- **Start record:** if no check is due, say when it can be and let the user leave. The first check starts the clock.
  The **first score is at a later check**.
- Blocked states before step 1: 5 slots full, price protection on, wallet lacks the safety deposit.

## 4. Your account `/you`

```
┌ surface ───────────────────────────────────────────────────┐
│ You have $12,400 in the fund. One thing is ready to collect.
├────────────────────────────────────────────────────────────┤
│ Ready now    Safety deposit, strategy 2        [ Collect ] │
│ Waiting      Fee for strategy 1, ready 22 Dec              │
├────────────────────────────────────────────────────────────┤
│ Your money      share of fund, value  [Add] [Withdraw]     │
│ Your strategies open first, then closed                    │
└────────────────────────────────────────────────────────────┘
```
- Two states only: **ready** and **waiting (with the date)**. Ready goes on top.
- Fees can shrink before they're ready. Say so next to each waiting fee.
- A collected fee is fund shares: the done screen offers Withdraw.
- Without a wallet: explain the page and offer Connect.

**Add money / Withdraw panel.** Amount, then **both tokens** with exact numbers from a simulation. Deposit has a
maximum for each token (slippage setting). Withdraw has **no minimum** in the contract: say the token mix can differ
from the preview. If a strategy has money in a vault, vault shares move too and must be listed.

## 5. How it works `/how`

A reading page: one column, under 75 characters a line, no wallet.
1. The idea, with one small shaft picture.
2. What a check does, as a real sequence.
3. **Who can do what:** table of depositor, manager, runner, anyone, admin.
4. **What can go wrong:** trading losses, deposit doesn't cover them, vault and price-feed risk, admin powers.
5. **What isn't proven:** a good record doesn't show skill or profit. Not audited.
6. Settings of this deployment, read from the contracts where they can be.

The Add money panel links to section 4 and 5.

## 6. Past days `/past`

The existing replay, unchanged in design. Permanent label on the surface: "Recorded trading, simulated fund. Nothing
here sends a transaction." No wallet button on this page.

---

## What the contracts need first

| Need | Why | Status |
|---|---|---|
| Events for `setStrategy`, `fund`, `release`, `postBond`, `withdrawBond`, `refill` | timeline and code history | missing |
| A read function for the crash limit | `positionLimit` only works while a strategy is running | missing |
| Preview of withdrawal amounts | `exit` returns nothing | simulate with transfer tracing, or a helper |
| Dollar limit at past checks | `EpochSettled` has the record, not the fund value | old-block reads, or add it to an event |
| Fees each strategy earned | not recorded per move | left off the pages |
| Who may run, which code is allowed | see below | proposal, not approved |
| Losses during runs must count | see below | proposal, not approved |

**Correction:** the five slots are shared by **all** funds in a deployment, not five per fund. With more than one
fund, the Fund page shows its own strategies and how many slots are free overall. The limits and loss fix are designed
in `DESIGN_LIMITS_AND_LOSSES.md`.

## Who may do what (proposal)

1. **Which code may trade fund money:** an admin-approved list, checked when a strategy is opened and when its code is
   changed. Closing never depends on it. Don't approve `BatchStrategy` (the manager trades by hand through it) or
   upgradeable contracts. Approval covers code, not the manager's settings.
2. **Who may call `run`:** enforced by the hook, per strategy: the manager and one named runner by default, "anyone"
   if the manager chooses. Checks and protective actions stay open to anyone. Cost: if the manager and runner stop,
   the strategy stops adjusting, including stepping out. Automatic runs from swaps need their own admin approval, as
   now.
3. **Neither list stops a bad manager.** Needed as well: money lost during runs counts against the record even when
   nothing was in the pool at the start of the period, and a loss limit per day, not only per period.

### The test behind point 3 (2026-12-01, temporary test, removed)
Test settings (1% loss limit per period; the deploy preset has 2%). A manager used `BatchStrategy` to trade back and
forth, held no positions at any check, and topped the strategy back up after each one. 100 periods:
- record stayed at exactly 1.00, safety deposit untouched
- value of one fund share fell 0.53%; fund value went from 999.99 to 994.65 token1
- the strategy never held more than about 1% of the fund (about 9.9 token1), so the fund lost over half that much
- the trading was swaps only, so the loss is swap costs. The test's outside liquidity was far larger than the fund's,
  so most fees should have gone to it (the split wasn't measured). Not tested: whether the manager can profit, which
  would depend on providing much of that liquidity themselves

Related and already known: `test/IdleLoss.t.sol` (price losses on positions added after a period opens).
100 test periods are about 17 simulated hours. How fast this goes on a live chain depends on how often a check is due.

## What the research gave each choice

| Choice | From |
|---|---|
| Step list, buttons named after the next step, safe to leave | [NN/g on wizards](https://www.nngroup.com/articles/wizards/) |
| Multi-session flow with a visible status per step | [GOV.UK: complete multiple tasks](https://design-system.service.gov.uk/patterns/complete-multiple-tasks/) |
| Review with change links before committing | [GOV.UK: check answers](https://design-system.service.gov.uk/patterns/check-answers/) |
| Done screen says what happens next and when | [GOV.UK: confirmation pages](https://design-system.service.gov.uk/patterns/confirmation-pages/) |
| Two levels of detail at most | [NN/g: progressive disclosure](https://www.nngroup.com/articles/progressive-disclosure/) |
| Empty areas explain and offer the action | [NN/g: empty states](https://www.nngroup.com/articles/empty-state-interface-design/) |
| Waiting vs ready for things to collect | [Lido: claim status](https://help.lido.fi/en/articles/8228629-how-do-i-know-if-my-withdrawal-can-be-claimed) |
| Pending, replaced and cancelled transactions | [Alchemy: transaction states](https://www.alchemy.com/docs/ethereum-transactions-pending-mined-dropped-replaced) |
| Separate power to move money from power to reduce risk | [Morpho vault roles](https://docs.morpho.org/curate/concepts/roles/) |
| Risk and role sections in the product | [Tenderly's Morpho vault module](https://docs.tenderly.co/defi-modules/morpho), [Morpho risk docs](https://docs.morpho.org/learn/resources/risks/) |

Limits of the research: no user testing, and no live vault app was opened (they need a browser session). Vault and
position pages are known here from their docs and search summaries. The layouts above are my design, not copies.
