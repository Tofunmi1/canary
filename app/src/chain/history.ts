// what happened, rebuilt from the chain's own records. money added or returned, deposit changes and code changes
// leave no record yet, so they are NOT in here
import { keccak256, encodeAbiParameters, parseEventLogs, type Hex, type Log } from "viem";
import { adaptiveAbi, genericAbi, hookAbi, poolAbi, positionsAbi, routerAbi } from "./abi";
import { client, type Deployment } from "./core";
import { num, same, sqrtToPrice } from "./math";
import { REGIMES } from "./words";

export type RangeChange = { lo: number; hi: number; L: bigint };
export type SwapMade = { sold: "tETH" | "tUSDC"; paid: number; got: number; price: number };

export type Group = "move" | "check" | "manager" | "protection" | "other";

export type Item = {
  key: string;
  id: number;
  time: number;
  tx: Hex;
  group: Group;
  title: string;
  lines: string[]; // shown when the row is opened
};

export type Check = { time: number; score: number; atWork: number; before: number; after: number; runLost: number }; // before/after = W

export type Past = {
  id: number;
  curator: Hex;
  code: Hex;
  opened: number;
  closed: number | null;
  items: Item[]; // newest first
  checks: Check[];
  spans: { lo: number; hi: number; L: bigint; from: number; to: number | null }[]; // when each range was in place
  moves: number[]; // times of the strategy's own moves
  lostSince: number; // given away in runs since the last check
};

// somebody putting money into the fund or taking it out
export type Flow = { time: number; who: string; units: bigint } & ({ kind: "in"; paid0: number; paid1: number } | { kind: "out" });

// every liquidity position in the pool, whoever it belongs to
export type Held = { sender: string; salt: bigint; lo: number; hi: number; L: bigint };
export type Trade = { time: number; tx: Hex; sender: string; sold: "tETH" | "tUSDC"; eth: number; usdc: number; price: number };
export type MySwap = { time: number; tx: Hex; trader: string; zeroForOne: boolean; paid: number; got: number };
export type RangeEvent = {
  time: number;
  tx: Hex;
  owner: string;
  lo: number;
  hi: number;
  liquidity: bigint; // + added, - removed, 0 fees only
  amount0: number; // from the owner's side, fees included
  amount1: number;
  fee0: number;
  fee1: number;
};

export type History = {
  held: Held[];
  trades: Trade[]; // oldest first
  swaps: MySwap[]; // the ones made through our router
  ranges: RangeEvent[];
  flows: Flow[]; // oldest first
  prices: { time: number; price: number }[];
  byId: Map<number, Past>;
  lastCheck: Map<number, Check>;
};

type Raw = Log & { blockNumber: bigint; logIndex: number; transactionHash: Hex };
type Decoded = Raw & { eventName: string; args: Record<string, never> };

let seen: Raw[] = [];
let upTo = -1n;
let forHook = "";
const stamps = new Map<bigint, number>();

export function poolId(d: Deployment): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "address" }, { type: "address" }, { type: "uint24" }, { type: "int24" }, { type: "address" }],
      [d.token0, d.token1, 0x800000, d.spacing, d.hook],
    ),
  );
}

// one fetch at a time. two overlapping ones would both ask for the same blocks and keep every record twice
let queue: Promise<unknown> = Promise.resolve();
function fetchLogs(d: Deployment) {
  const next = queue.then(() => fetchNew(d));
  queue = next.catch(() => {});
  return next;
}

async function fetchNew(d: Deployment) {
  const head = await client.getBlockNumber();
  if (forHook !== d.hook || head < upTo) {
    seen = [];
    upTo = -1n;
    forHook = d.hook;
    stamps.clear();
  }
  if (head > upTo) {
    // in slices: a long chain's whole history is tens of megabytes, and one request that big fails in some browsers
    const STEP = 150n;
    const logs: Raw[] = [];
    for (let from = upTo + 1n; from <= head; from += STEP) {
      const to = from + STEP - 1n > head ? head : from + STEP - 1n;
      logs.push(
        ...((await client.getLogs({
          address: [d.hook, d.generic, d.adaptive, d.manager, d.router, d.positions],
          fromBlock: from,
          toBlock: to,
        })) as Raw[]),
      );
    }
    seen.push(...logs);
    upTo = head;
  }
  const missing = [...new Set(seen.map((l) => l.blockNumber))].filter((b) => !stamps.has(b));
  await Promise.all(
    missing.map(async (b) => stamps.set(b, Number((await client.getBlock({ blockNumber: b })).timestamp))),
  );
}

const usd = (n: number) => {
  const digits = n < 100 ? 2 : 0;
  return "$" + n.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits });
};
const priceText = (n: number) => n.toLocaleString("en-US", { maximumFractionDigits: 0 });
export const tickRange = (r: { lo: number; hi: number }) =>
  `${priceText(1.0001 ** r.lo)} to ${priceText(1.0001 ** r.hi)}`;
const percent = (x: number) => (x * 100).toFixed(2) + "%";

export async function readHistory(d: Deployment): Promise<History> {
  await fetchLogs(d);
  const pid = poolId(d);
  const decode = (abi: unknown, address: string) =>
    parseEventLogs({ abi: abi as never, logs: seen.filter((l) => same(l.address, address)) }) as unknown as Decoded[];
  const all = [
    ...decode(hookAbi, d.hook),
    ...decode(genericAbi, d.generic),
    ...decode(adaptiveAbi, d.adaptive),
    ...decode(routerAbi, d.router),
    ...decode(positionsAbi, d.positions),
    ...decode(poolAbi, d.manager).filter((l) => (l.args as unknown as { id: Hex }).id === pid),
  ].sort((a, b) => (a.blockNumber === b.blockNumber ? a.logIndex - b.logIndex : a.blockNumber < b.blockNumber ? -1 : 1));

  const byId = new Map<number, Past>();
  const lastCheck = new Map<number, Check>();
  const prices: History["prices"] = [];
  const flows: Flow[] = [];
  const pool = new Map<string, Held>();
  const trades: Trade[] = [];
  const swapsByRouter: MySwap[] = [];
  const rangeEvents: RangeEvent[] = [];
  const holding = new Map<number, Map<string, { lo: number; hi: number; L: bigint; span: number }>>();
  const w0 = num(BigInt(d.w0));

  const txs: Decoded[][] = [];
  for (const l of all) {
    const last = txs.at(-1);
    if (last && last[0].transactionHash === l.transactionHash) last.push(l);
    else txs.push([l]);
  }

  for (const logs of txs) {
    const time = stamps.get(logs[0].blockNumber)!;
    const tx = logs[0].transactionHash;
    const names = new Set(logs.map((l) => l.eventName));
    // position changes and our own swaps that no run has claimed yet
    let changes: { id: number; lo: number; hi: number; dL: bigint }[] = [];
    let swaps: SwapMade[] = [];
    let explain: string[] = [];
    const touched = new Set<number>();
    let n = 0;
    const add = (id: number, group: Group, title: string, lines: string[] = []) => {
      byId.get(id)?.items.push({ key: `${tx}-${n++}`, id, time, tx, group, title, lines });
    };
    const taken = (id: number) => {
      const mine = changes.filter((c) => c.id === id);
      changes = changes.filter((c) => c.id !== id);
      return mine;
    };
    const describe = (mine: typeof changes) =>
      mine.map(
        (c) => `${c.dL > 0n ? "Added" : "Removed"} range ${tickRange(c)} (liquidity ${Math.abs(num(c.dL)).toFixed(2)})`,
      );

    for (const l of logs) {
      const a = l.args as unknown as Record<string, bigint & number & string & boolean>;
      if (l.eventName === "Swap") {
        const price = sqrtToPrice(a.sqrtPriceX96);
        const lastP = prices.at(-1);
        if (lastP && lastP.time === time) lastP.price = price;
        else prices.push({ time, price });
        {
          const a0 = num(a.amount0);
          const a1 = num(a.amount1);
          trades.push({ time, tx, sender: a.sender, sold: a0 < 0 ? "tETH" : "tUSDC", eth: Math.abs(a0), usdc: Math.abs(a1), price });
        }
        if (same(a.sender, d.hook)) {
          // amounts are from the swapper's side: negative is paid in
          const a0 = num(a.amount0);
          const a1 = num(a.amount1);
          swaps.push(
            a0 < 0 ? { sold: "tETH", paid: -a0, got: a1, price } : { sold: "tUSDC", paid: -a1, got: a0, price },
          );
        }
      } else if (l.eventName === "Deposit") {
        flows.push({ time, who: a.to, units: a.units, kind: "in", paid0: num(a.paid0), paid1: num(a.paid1) });
      } else if (l.eventName === "Exit") {
        flows.push({ time, who: a.owner, units: a.units, kind: "out" });
      } else if (l.eventName === "Swapped") {
        swapsByRouter.push({ time, tx, trader: a.trader, zeroForOne: a.zeroForOne, paid: num(a.paid), got: num(a.got) });
      } else if (l.eventName === "Changed") {
        rangeEvents.push({
          time,
          tx,
          owner: a.owner,
          lo: Number(a.lo),
          hi: Number(a.hi),
          liquidity: a.liquidity,
          amount0: num(a.amount0),
          amount1: num(a.amount1),
          fee0: num(a.fee0),
          fee1: num(a.fee1),
        });
      } else if (l.eventName === "ModifyLiquidity") {
        {
          const m = l.args as unknown as { sender: string; salt: Hex; tickLower: number; tickUpper: number; liquidityDelta: bigint };
          const k = `${m.sender}:${m.salt}:${m.tickLower}:${m.tickUpper}`;
          const h = pool.get(k) ?? { sender: m.sender, salt: BigInt(m.salt), lo: Number(m.tickLower), hi: Number(m.tickUpper), L: 0n };
          h.L += m.liquidityDelta;
          pool.set(k, h);
        }
        const id = Number(BigInt(a.salt as unknown as Hex)) - 1;
        const dL = a.liquidityDelta as bigint;
        // salts of the fund's own positions are far outside any strategy id. zero change = just collecting fees
        if (!same(a.sender, d.hook) || id < 1 || !byId.has(id) || dL === 0n) continue;
        const lo = Number(a.tickLower);
        const hi = Number(a.tickUpper);
        changes.push({ id, lo, hi, dL });
        touched.add(id);
      } else if (l.eventName === "SleeveOpened") {
        const id = Number(a.id);
        byId.set(id, {
          id,
          curator: a.curator,
          code: a.strategy,
          opened: time,
          closed: null,
          items: [],
          checks: [],
          spans: [],
          moves: [],
          lostSince: 0,
        });
        holding.set(id, new Map());
        add(id, "manager", "Opened");
      } else if (l.eventName === "Placed") {
        explain = [
          a.parked
            ? "The strategy says: stepping aside."
            : `The strategy says: centred near ${priceText(1.0001 ** Number(a.centre))}, about ${(Number(a.half) / 100).toFixed(1)}% each side.`,
        ];
      } else if (l.eventName === "Quoted") {
        const lean = Number(a.lean) / 100;
        explain = [
          `The strategy says: ${REGIMES[Number(a.regime)].toLowerCase()}, centred near ${priceText(1.0001 ** Number(a.centre))}, core about ${(Number(a.half) / 100).toFixed(1)}% each side.`,
          Math.abs(lean) < 1
            ? "Its two tokens were about balanced."
            : `It held too much ${lean > 0 ? "tETH" : "tUSDC"} (${Math.abs(lean).toFixed(0)}% of the way to all one token).`,
        ];
      } else if (l.eventName === "Session") {
        const id = Number(a.id);
        const mine = taken(id);
        const before = num(a.valueBefore);
        const after = num(a.valueAfter);
        const added = mine.filter((c) => c.dL > 0n).length;
        const removed = mine.length - added;
        const parts = [];
        if (removed) parts.push(`removed ${removed}`);
        if (added) parts.push(`added ${added}`);
        if (swaps.length) parts.push(`swapped ${swaps.map((s) => s.sold).join(", ")}`);
        const title = parts.length
          ? added || removed
            ? `Moved its ranges: ${parts.join(", ")}`
            : `Traded: ${parts.join(", ")}`
          : "Ran and changed nothing";
        add(id, "move", title, [
          ...explain,
          ...describe(mine),
          ...swaps.map(
            (s) =>
              `Swapped ${s.paid.toFixed(s.sold === "tETH" ? 4 : 2)} ${s.sold} for ${s.got.toFixed(s.sold === "tETH" ? 2 : 4)} ${s.sold === "tETH" ? "tUSDC" : "tETH"}.`,
          ),
          `Value before and after: ${usd(before)} to ${usd(after)}.`,
          `Asked by ${same(a.caller, byId.get(id)?.curator) ? "its manager" : same(a.caller, d.market) ? "the test runner" : a.caller}.`,
        ]);
        const doer = byId.get(id);
        if (doer) {
          doer.moves.push(time);
          doer.lostSince += Math.max(0, before - after);
        }
        swaps = [];
        explain = [];
      } else if (l.eventName === "EpochSettled") {
        const id = Number(a.sleeve);
        const past = byId.get(id);
        if (!past) continue;
        const check: Check = {
          time,
          score: num(a.excessWad),
          atWork: num(a.executedFractionWad),
          before: past.checks.at(-1)?.after ?? 1,
          after: num(a.wealthWad),
          runLost: past.lostSince,
        };
        past.checks.push(check);
        lastCheck.set(id, check);
        const was = w0 * check.before;
        const is = w0 * check.after;
        const flat = percent(is) === percent(was);
        add(
          id,
          "check",
          flat
            ? `Check: limit stayed at ${percent(is)} of the fund`
            : `Check: limit ${is > was ? "rose" : "fell"} from ${percent(was)} to ${percent(is)}`,
          [
            `Score for the period: ${(check.score * 100).toFixed(4)}%.`,
            check.score < 0
              ? "A bad score counts by the most it had in the pool during the period, and money it gave away in runs counts in full."
              : `How much of its allowance was in the pool when the period began: ${(check.atWork * 100).toFixed(0)}%. A good score counts in that proportion.`,
          ],
        );
      } else if (l.eventName === "Poked") {
        for (const p of byId.values()) p.lostSince = 0; // the contracts start counting again here too
      } else if (l.eventName === "Configured") {
        add(Number(a.id), "manager", "Settings saved");
      } else if (l.eventName === "SleeveClosed") {
        const id = Number(a.id);
        add(id, "manager", "Closed", describe(taken(id)));
        const past = byId.get(id);
        if (past) past.closed = time;
      } else if (l.eventName === "Stopped") {
        add(Number(a.id), "protection", "Scored early after a large loss. It waits for the next check.");
      } else if (l.eventName === "Deleveraged") {
        const id = Number(a.id);
        add(id, "protection", "Its positions were removed because price protection was on", describe(taken(id)));
      } else if (l.eventName === "FeeCharged") {
        add(Number(a.id), "check", `Manager fee set aside: ${usd(num(a.feeValue))}, paid later as fund shares`);
      } else if (l.eventName === "FeeClawed") {
        add(Number(a.id), "check", "Some waiting manager fee was taken back after a loss");
      } else if (l.eventName === "FeeReleased") {
        add(Number(a.id), "manager", "Manager collected a fee as fund shares");
      } else if (l.eventName === "BondSlashed") {
        add(Number(a.id), "protection", `Part of the safety deposit went to the fund: ${usd(num(a.slashed))}`);
      } else if (l.eventName === "AutoRan" && !a.ok) {
        add(Number(a.id), "move", "A swap tried to run it automatically. It failed, and no reason is recorded.");
      }
    }

    // whatever no run claimed was done TO the strategy
    for (const id of new Set(changes.map((c) => c.id))) {
      const cause = names.has("Poked")
        ? "A check made its positions smaller"
        : names.has("Exit")
          ? "A withdrawal from the fund made its positions smaller"
          : names.has("Deposit")
            ? "A deposit into the fund made its positions bigger"
            : "Its positions were changed by the fund";
      add(id, names.has("Poked") ? "check" : "other", `${cause} (not a strategy move)`, describe(taken(id)));
    }

    // remember where the ranges were after this transaction
    for (const id of touched) {
      const past = byId.get(id)!;
      const open = holding.get(id)!;
      for (const l of logs) {
        if (l.eventName !== "ModifyLiquidity") continue;
        const a = l.args as unknown as { salt: Hex; liquidityDelta: bigint; tickLower: number; tickUpper: number };
        if (Number(BigInt(a.salt)) - 1 !== id || a.liquidityDelta === 0n) continue;
        const k = `${a.tickLower}:${a.tickUpper}`;
        const r = open.get(k) ?? { lo: Number(a.tickLower), hi: Number(a.tickUpper), L: 0n, span: -1 };
        r.L += a.liquidityDelta;
        open.set(k, r);
      }
      for (const [k, r] of open) {
        const span = r.span >= 0 ? past.spans[r.span] : null;
        if (span && span.L === r.L) continue;
        if (span) span.to = time;
        if (r.L > 0n) r.span = past.spans.push({ lo: r.lo, hi: r.hi, L: r.L, from: time, to: null }) - 1;
        else open.delete(k);
      }
    }
  }
  for (const p of byId.values()) p.items.reverse();
  const heldNow = [...pool.values()].filter((h) => h.L > 0n);
  return { held: heldNow, trades, swaps: swapsByRouter, ranges: rangeEvents, flows, prices, byId, lastCheck };
}
