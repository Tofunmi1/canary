// the depositor's side: exact previews, and how their money has done
import { maxUint256, type Log } from "viem";
import { hookAbi, tokenAbi } from "./abi";
import { client, type Deployment } from "./core";
import type { Flow } from "./history";
import { num, same } from "./math";

export type Amounts = { t0: bigint; t1: bigint };

// several calls in one pretend block, each seeing what the ones before it did
export async function simulated<T>(me: `0x${string}`, calls: unknown[]) {
  const out = await client.simulateCalls({ account: me, calls: calls as never });
  return out.results as unknown as { status: string; error?: Error; result?: T; logs?: Log[] }[];
}

// what a deposit of `units` would cost, to the wei. the contracts have no preview call, so the whole deposit is
// simulated. the mint in front is LOCAL ONLY: it lets the sum work for somebody who doesn't have enough yet
export async function previewDeposit(d: Deployment, me: `0x${string}`, units: bigint): Promise<Amounts> {
  const big = 10n ** 30n;
  const calls = [
    ...[d.token0, d.token1].map((to) => ({ to, abi: tokenAbi, functionName: "mint", args: [me, big] })),
    ...[d.token0, d.token1].map((to) => ({ to, abi: tokenAbi, functionName: "approve", args: [d.hook, maxUint256] })),
    { to: d.hook, abi: hookAbi, functionName: "deposit", args: [0, units, maxUint256, maxUint256, me] },
  ];
  const r = await simulated<[bigint, bigint]>(me, calls);
  const last = r[r.length - 1];
  if (last.status !== "success") throw last.error;
  return { t0: last.result![0], t1: last.result![1] };
}

// exit returns nothing, so: balances, exit, balances again, all inside one simulated block
export async function previewWithdraw(d: Deployment, me: `0x${string}`, units: bigint): Promise<Amounts> {
  const bal = (to: `0x${string}`) => ({ to, abi: tokenAbi, functionName: "balanceOf", args: [me] });
  const calls = [bal(d.token0), bal(d.token1), { to: d.hook, abi: hookAbi, functionName: "exit", args: [0, units, me] }, bal(d.token0), bal(d.token1)];
  const r = await simulated<bigint>(me, calls);
  if (r[2].status !== "success") throw r[2].error;
  return { t0: r[3].result! - r[0].result!, t1: r[4].result! - r[1].result! };
}

export async function balances(d: Deployment, me: `0x${string}`): Promise<Amounts> {
  const [t0, t1] = await Promise.all(
    [d.token0, d.token1].map((address) =>
      client.readContract({ address, abi: tokenAbi, functionName: "balanceOf", args: [me] }),
    ),
  );
  return { t0, t1 };
}

// the tokens this account put in and still has in, so the fund can be compared with just keeping them. null when
// the numbers wouldnt add up, for example shares that arrived as manager fees
export function keptTokens(flows: Flow[], me: string, unitsNow: bigint) {
  let units = 0n;
  let t0 = 0;
  let t1 = 0;
  const mine = flows.filter((f) => same(f.who, me));
  for (const f of mine) {
    if (f.kind === "in") {
      units += f.units;
      t0 += f.paid0;
      t1 += f.paid1;
    } else {
      if (units === 0n || f.units > units) return { mine, held: null };
      const left = 1 - num(f.units) / num(units);
      t0 *= left;
      t1 *= left;
      units -= f.units;
    }
  }
  return { mine, held: units === unitsNow && units > 0n ? { t0, t1 } : null };
}
