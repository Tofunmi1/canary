// everything the app says about strategies and refusals, in plain words
import { BaseError, ContractFunctionRevertedError, UserRejectedRequestError } from "viem";

export type Preset = { name: string; does: string; swaps: boolean };

// same order as StrategyPresets.Family
export const PRESETS: Preset[] = [
  { name: "Fixed range", does: "One range about 3% each side of the price. It stays where it was put.", swaps: false },
  {
    name: "Recentre",
    does: "One range about 3% each side. When the price drifts about 1.5% away, it swaps back to half and half and moves the range. At most once an hour.",
    swaps: true,
  },
  {
    name: "Width follows swings",
    does: "Like Recentre, but the range gets wider when the price swings more.",
    swaps: true,
  },
  {
    name: "Passive rebalance",
    does: "A range, plus a one-sided order made from what's left over. It moves both as the price drifts.",
    swaps: false,
  },
  { name: "One-sided", does: "Swaps into tETH and offers it in a range just above the price.", swaps: true },
  {
    name: "Flipping order",
    does: "One narrow one-sided range next to the price. After the price moves on, it places the next one.",
    swaps: false,
  },
  { name: "Stacked ranges", does: "Three ranges on top of each other: narrow, middle and wide.", swaps: true },
  { name: "Keeps more tETH", does: "Like Recentre, but aims to hold 70% tETH.", swaps: true },
  { name: "Slow follower", does: "Centres its range on a slow average of the price, so it lags behind moves.", swaps: true },
  { name: "Steps aside", does: "Like Recentre, but takes everything out while the price is moving sharply.", swaps: true },
];

export const ADAPTIVE = {
  name: "Adaptive",
  does: "Five ranges. They get wider when the price swings, lean away from whichever token it holds too much of, and come out for a while after a sharp jump. It swaps only when badly one-sided.",
  swaps: true,
};

// the only strategy in this repo with a positive result: one static band on a pegged pair, held (docs/STABLE_BAND.md)
export const BAND = {
  name: "Held band",
  does: "One narrow band around the price, opened once, then never moved, never resized, never re-centred. It pulls out if the pool is pushed away from the feed, and stops for good if the feed itself walks off. Its one measured result is on a pegged pair; on a volatile one it mostly sits out, which is also the right answer there.",
};

export const REGIMES = ["Calm", "Careful", "Stepped out"];

// why the contracts said no
const SAYS: Record<string, string> = {
  NothingToDo: "The strategy has nothing to do right now. Its rules say stay put.",
  PoolAway: "The pool price is too far from the price feed, so the strategy won't quote.",
  OverCap: "That would hold more than the limit allows.",
  Leaked: "This would lose more than one period allows.",
  RunLossLimit: "The fund has lost as much to strategy runs as it allows for now. Strategies can still take money out.",
  Deviation: "The pool price is too far from the price feed.",
  Overspent: "It tried to spend money it doesn't have.",
  NotDue: "It isn't due yet.",
  NotNormal: "Price protection is on, so this is paused.",
  NotCurator: "Only this strategy's manager can do that.",
  NotConfigured: "The strategy hasn't been set up yet.",
  BadConfig: "The strategy won't accept these settings.",
  TooMany: "All five slots are full.",
  BondTooSmall: "The safety deposit is below the minimum.",
  BondLocked: "The safety deposit is still locked.",
  NoReserve: "The fund doesn't have that much free.",
  NotActive: "This strategy is closed or has nothing to remove.",
  BadRange: "The contract refused these numbers.",
  TransferFailed: "A token transfer failed. Check the balance and the approval.",
  TooLittle: "The swap would return too little.",
  Locked: "Canary is in the middle of something else.",
  TooLittleOut: "The price moved past your limit. Nothing was swapped.",
  TooMuchIn: "The price moved past your limit. Nothing was swapped.",
  PoolCantFill: "The pool can't fill a trade that big.",
  SafeCastOverflow: "The pool can't fill a trade that big.",
  Slippage: "The price moved past your limit. Nothing changed.",
  Expired: "This took too long to go through. Try again.",
  NotYours: "That isn't a position this account has.",
  AlreadyStopped: "It has already stopped. Only the manager can restart it.",
};

// 0.00092 reads better than 0.00, and 1.97 stays 1.97
const show = (x: number) => (x >= 0.01 ? x.toFixed(2) : x.toPrecision(2));

export function why(e: unknown): string {
  if (e instanceof BaseError) {
    if (e.walk((x) => x instanceof UserRejectedRequestError)) return "You rejected it in your wallet. Nothing was sent.";
    const r = e.walk((x) => x instanceof ContractFunctionRevertedError);
    if (r instanceof ContractFunctionRevertedError) {
      const name = r.data?.errorName ?? "";
      // the refusal is the point: say it with the pool's own numbers, not just the error name
      const args = (r.data?.args ?? []) as readonly unknown[];
      if (name === "TooVolatile" && args.length === 2) {
        const s2 = Number(BigInt(args[0] as bigint)) / 1e18;
        const cap = Number(BigInt(args[1] as bigint)) / 1e18;
        return `The pool refused this strategy. Its own reading of fees against loss is ${show(s2)}, above the ${show(cap)} it allows, so no strategy may open here. Nothing was opened and no money moved.`;
      }
      if (name === "NoMargin" && args.length === 2) {
        return `The hook has ${args[0]} of the ${args[1]} bars of this pool's history it needs before it will admit anything. Nothing was opened.`;
      }
      if (name === "PoolAway" && args.length === 1) {
        return `The pool is ${args[0]} ticks away from the price feed, further than the band allows. It stays out.`;
      }
      if (SAYS[name]) return SAYS[name];
      return name ? `The contract refused: ${name}.` : "The contract refused this without giving a reason.";
    }
    return e.shortMessage;
  }
  return e instanceof Error ? e.message : String(e);
}
