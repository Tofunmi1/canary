# Delayed withdrawals (perps, options, request / claim protocols): design only, 2026-11-30

**Nothing here is built.** A delayed protocol must NOT be approved as a receipt today: `redeemOutside` would burn its
shares, see nothing come back, charge the whole cost as a loss, and the later payment would land on the hook outside
any book's ledger.

## What already works unchanged
Deposits, exits and closing only move SHARES. A leaver handed shares of a delayed position can request their own
withdrawal and wait. So the instant exit promise survives: you get your part at once, in shares; cash when the
protocol pays. Caps, cost accounting and "wealth cant rise while money is out" also carry over.

Only one thing doesn't fit: **bringing money home takes two steps**, and in between there is a claim, not shares and
not tokens.

## The rule that decides the design
Whatever exists between request and claim must still be **splittable and transferable**, or a depositor leaving in the
middle has nothing to take. (ERC-7540 request ids, as specified, are not a transferable splittable token.)

So a delayed receipt must provide:
```solidity
function request(uint256 shares) external returns (uint256 ticket);       // takes the shares
function split(uint256 ticket, uint256 num, uint256 den, address to) external returns (uint256 newTicket);
function claim(uint256 ticket, address to) external;                      // pays pool tokens, reverts until ready
```
A protocol without `split` gets it from its wrapper: the wrapper holds the protocol's own request and issues tickets
as fractions of it.

## Hook changes it would need
| | change |
|---|---|
| state | per sleeve one open ticket beside `Outside`: `(vault, ticket, cost0, cost1, requestedAt)`; per book a short list of parked tickets (bounded, deposit and exit walk it) |
| `requestOutside(id, shares)` | moves that fraction of cost onto the ticket. still counts as money out: size, 20% line, no wealth rise |
| `claimOutside(id)` | balance measured like a redeem. gain to the book, shortfall charged, same code |
| exit | `split` the ticket by the leaver's fraction and send it to them |
| deposit | **refused while a ticket is open** in the book. a newcomer cant bring half a ticket, and pricing one means trusting a value |
| close | tickets park like shares do. unvested fees forfeited |
| never paid | after a per-receipt deadline anyone may write the ticket off: full cost charged to the score, ticket parked for the book |

Estimate: 150 to 220 new lines, mostly in `LogicOutside`. `LogicScore` has about 1.1 KB left and closing lives there,
so ticket parking has to go through a module with room.

## What stays hard
1. **Who manages an open perp.** A perp needs margin top ups and closing decisions while it is open. If the wrapper
   has its own operator, that operator is a curator outside every Canary limit. A wrapper should run fixed rules, or
   take orders only from the sleeve's curator within bounds the hook can see. Neither is designed.
2. **Loss timing.** The loss is known only at claim. A curator can postpone it by not claiming. The freeze on wealth
   and the write off deadline limit this but dont remove it.
3. **Blocked deposits.** One slow ticket closes a book to new money for as long as it takes.
4. **Liquidation while waiting**, and a venue that pays a third asset: the wrapper must convert to the pool tokens.

## Recommendation
Don't build it until there is **one specific protocol** to build it for. Its request, claim, margin and failure rules
will decide points 1 and 3, and a general version written first would likely guess them wrong.
