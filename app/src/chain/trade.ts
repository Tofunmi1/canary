// swapping, and putting your own range in the pool
import { encodeAbiParameters, keccak256, maxUint256, parseAbi, parseEventLogs, type Address } from "viem";
import { hookAbi, positionsAbi, routerAbi, tokenAbi } from "./abi";
import { client, type Deployment } from "./core";
import { poolId, type RangeEvent } from "./history";
import { num, same, sqrtToPrice, tickPrice } from "./math";
import { simulated } from "./money";

export type Pool = { price: number; tick: number; fee: number; liveFee: boolean };

export async function readPool(d: Deployment): Promise<Pool> {
  // slot0 of the pool, straight out of the manager's storage (pools live at mapping slot 6)
  const slot = keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [poolId(d), 6n]));
  const [word, liveFee] = await Promise.all([
    client.readContract({
      address: d.manager,
      abi: parseAbi(["function extsload(bytes32) view returns (bytes32)"]),
      functionName: "extsload",
      args: [slot],
    }),
    client.readContract({ address: d.hook, abi: hookAbi, functionName: "feeLive" }),
  ]);
  const w = BigInt(word);
  const tick = Number(BigInt.asIntN(24, w >> 160n));
  const lpFee = Number((w >> 208n) & 0xffffffn);
  return { price: sqrtToPrice(w & ((1n << 160n) - 1n)), tick, fee: lpFee / 1e6, liveFee: liveFee as boolean };
}

// in the live fee mode the hook sets the fee per swap and per direction
export async function feeFor(d: Deployment, pool: Pool, zeroForOne: boolean) {
  if (!pool.liveFee) return pool.fee;
  return Number(await client.readContract({ address: d.hook, abi: hookAbi, functionName: "currentFee", args: [zeroForOne] })) / 1e6;
}

export type Quote = { paid: bigint; got: bigint; priceAfter: number };

export async function quote(d: Deployment, zeroForOne: boolean, specified: bigint): Promise<Quote> {
  const r = await client.simulateContract({
    address: d.router,
    abi: routerAbi,
    functionName: "quote",
    args: [zeroForOne, specified],
  });
  const [paid, got, after] = r.result as unknown as [bigint, bigint, bigint];
  return { paid, got, priceAfter: sqrtToPrice(after) };
}

export const deadline = (chainTime: number) => BigInt(Math.max(chainTime, Math.floor(Date.now() / 1000)) + 1200);

// ---------------------------------------------------------------- your own range

export const SPACING = 10;
export const EDGE = 887270; // all prices
export const tickAt = (price: number) => Math.round(Math.log(price) / Math.log(1.0001) / SPACING) * SPACING;

export type Needs = "both" | "eth" | "usdc";
export const needs = (price: number, lo: number, hi: number): Needs =>
  price <= tickPrice(lo) ? "eth" : price >= tickPrice(hi) ? "usdc" : "both";

// choose the size from a dollar target at spot. the simulation sets the actual token quote
export function liquidityForValue(price: number, lo: number, hi: number, amount: number) {
  const { eth, usdc } = amountsFor(price, lo, hi, 10n ** 18n);
  const scaled = Math.floor((amount / (eth * price + usdc)) * 1e6);
  if (!Number.isFinite(scaled) || scaled < 1) return null;
  const L = BigInt(scaled) * 10n ** 12n;
  return L < 2n ** 127n ? L : null;
}

export function amountsFor(price: number, lo: number, hi: number, L: bigint) {
  const a = Math.sqrt(tickPrice(lo));
  const b = Math.sqrt(tickPrice(hi));
  const s = Math.min(b, Math.max(a, Math.sqrt(price)));
  return { eth: num(L) * (1 / s - 1 / b), usdc: num(L) * (s - a) };
}

// exact cost of adding, to the wei. the mint in front is LOCAL ONLY, as for deposits
export async function previewAdd(d: Deployment, me: Address, lo: number, hi: number, L: bigint) {
  const calls = [
    ...[d.token0, d.token1].map((to) => ({ to, abi: tokenAbi, functionName: "mint", args: [me, 10n ** 30n] })),
    ...[d.token0, d.token1].map((to) => ({ to, abi: tokenAbi, functionName: "approve", args: [d.positions, maxUint256] })),
    { to: d.positions, abi: positionsAbi, functionName: "add", args: [lo, hi, L, maxUint256, maxUint256, maxUint256] },
  ];
  const r = await simulated(me, calls);
  const last = r[r.length - 1];
  if (last.status !== "success") throw last.error;
  // add returns net of collected fees, but its token caps are on principal
  const [change] = parseEventLogs({
    abi: positionsAbi,
    eventName: "Changed",
    logs: (last.logs ?? []).filter((l) => same(l.address, d.positions)),
  });
  if (!change) throw new Error("The simulation didn't return a range quote.");
  const { amount0, amount1, fee0, fee1 } = change.args;
  return { t0: fee0 - amount0, t1: fee1 - amount1 };
}

export type Position = {
  lo: number;
  hi: number;
  L: bigint;
  inRange: boolean;
  eth: number; // what's in it now, without the fees
  usdc: number;
  feeEth: number; // not collected yet
  feeUsdc: number;
  collectedEth: number;
  collectedUsdc: number;
  kept: { eth: number; usdc: number } | null; // the tokens put in and still in, for comparing with just keeping them
};

export async function readPositions(d: Deployment, me: Address, events: RangeEvent[], price: number): Promise<Position[]> {
  const mine = events.filter((e) => same(e.owner, me));
  const ranges = [...new Set(mine.map((e) => `${e.lo}:${e.hi}`))].map((k) => k.split(":").map(Number));
  const out: Position[] = [];
  for (const [lo, hi] of ranges) {
    const base = { address: d.positions, abi: positionsAbi } as const;
    const id = await client.readContract({ ...base, functionName: "id", args: [me, lo, hi] });
    const L = (await client.readContract({ ...base, functionName: "held", args: [id] })) as bigint;
    if (L === 0n) continue;
    const fees = await client.simulateContract({ ...base, functionName: "collect", args: [lo, hi], account: me });
    const [f0, f1] = fees.result as unknown as [bigint, bigint];
    let units = 0n;
    let eth = 0;
    let usdc = 0;
    let collectedEth = 0;
    let collectedUsdc = 0;
    for (const e of mine.filter((e) => e.lo === lo && e.hi === hi)) {
      collectedEth += e.fee0;
      collectedUsdc += e.fee1;
      if (e.liquidity > 0n) {
        units += e.liquidity;
        eth += -(e.amount0 - e.fee0);
        usdc += -(e.amount1 - e.fee1);
      } else if (e.liquidity < 0n && units > 0n) {
        const left = 1 - num(-e.liquidity) / num(units);
        eth *= left;
        usdc *= left;
        units += e.liquidity;
        if (units === 0n) collectedEth = collectedUsdc = 0; // closed completely: a later one starts fresh
      }
    }
    const now = amountsFor(price, lo, hi, L);
    out.push({
      lo,
      hi,
      L,
      inRange: needs(price, lo, hi) === "both",
      eth: now.eth,
      usdc: now.usdc,
      feeEth: num(f0),
      feeUsdc: num(f1),
      collectedEth,
      collectedUsdc,
      kept: units === L ? { eth, usdc } : null,
    });
  }
  return out;
}

export const rangeText = (lo: number, hi: number) => {
  if (lo <= -EDGE && hi >= EDGE) return "All prices";
  const p = (t: number) => tickPrice(t).toLocaleString("en-US", { maximumFractionDigits: 0 });
  return `$${p(lo)} to $${p(hi)}`;
};
