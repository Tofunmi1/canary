// what is true right now
import { decodeAbiParameters, encodeAbiParameters, type AbiParameter, type Address, type Hex } from "viem";
import { adaptiveAbi, bandAbi, genericAbi, hookAbi, tokenAbi } from "./abi";
import { client, type Deployment } from "./core";
import { num, rangeValue, same, sqrtToPrice, type Range } from "./math";
import { ADAPTIVE, BAND, PRESETS } from "./words";

export type Kind = "adaptive" | "general" | "band" | "other";
export type Step = "setup" | "place" | "start" | "running" | "closed";

export type Strategy = {
  id: number;
  curator: Address;
  code: Address;
  kind: Kind;
  preset: number | null; // general only: which ready made settings, if they still match one
  name: string;
  active: boolean;
  fresh: boolean;
  step: Step;
  W: number;
  depth: number; // share of the fund its record allows
  mayHold: number;
  holds: number;
  inPool: number;
  ranges: Range[];
  bond: number;
  bondUnlock: number;
  tranches: number;
  // the crash limit, read at rest: what the positions are worth and the most they may be. null when the feed is unusable
  inPositions: number | null;
  crashCap: number | null;
};

export type AdaptiveNow = { regime: number; lean: number; half: number; swing: number; quoted: boolean };

export type Snapshot = {
  block: bigint;
  time: number;
  mode: number; // 0 normal, 1 reduced, 2 frozen
  price: number;
  nav: number;
  navWei: bigint;
  units: bigint;
  reserveL: bigint;
  myUnits: bigint;
  myCash: bigint; // tUSDC in the wallet
  pokeDue: boolean;
  lastPoke: number;
  // the participation margin, read from the hook. s2 is WAD and (s2, bars) comes from the hook's own window;
  // bars < 4 means the hook has not watched this pool for long enough to have an opinion
  margin: { s2: bigint; bars: number; max: bigint };
  live: Strategy[];
};

const output = (abi: readonly unknown[], name: string) =>
  (abi as { type: string; name?: string; outputs?: AbiParameter[] }[]).find(
    (x) => x.type === "function" && x.name === name,
  )!.outputs!;
const GENERIC_CONFIG = output(genericAbi, "config");
const ADAPTIVE_CONFIG = output(adaptiveAbi, "config");
const BAND_CONFIG = output(bandAbi, "config");

export const presetConfig = (d: Deployment, i: number) => decodeAbiParameters(GENERIC_CONFIG, d.presets[i])[0];
export const adaptiveDefaults = (d: Deployment) => decodeAbiParameters(ADAPTIVE_CONFIG, d.adaptiveDefaults)[0];
export const bandDefaults = (d: Deployment) => decodeAbiParameters(BAND_CONFIG, d.bandDefaults)[0];
const encoded = (c: unknown): Hex => encodeAbiParameters(GENERIC_CONFIG, [c]);

export async function readStrategy(d: Deployment, id: number, nav: number, price: number): Promise<Strategy> {
  const hook = { address: d.hook, abi: hookAbi } as const;
  const [s, value, tranches] = await Promise.all([
    client.readContract({ ...hook, functionName: "getSleeve", args: [id] }),
    client.readContract({ ...hook, functionName: "sleeveValue", args: [id] }),
    client.readContract({ ...hook, functionName: "pendingTranches", args: [id] }),
  ]);
  // the crash limit is a separate read: it is the number that explains why a sleeve may hold less than its record
  let inPositions: number | null = null;
  let crashCap: number | null = null;
  try {
    const [pv, cap, ok] = (await client.readContract({
      ...hook,
      functionName: "positionCap",
      args: [id],
    })) as readonly [bigint, bigint, boolean];
    if (ok) {
      inPositions = num(pv);
      crashCap = num(cap);
    }
  } catch {
    // an older deployment has no positionCap; leave both null and say nothing rather than guess
  }
  const kind: Kind = same(s.strategy, d.adaptive)
    ? "adaptive"
    : same(s.strategy, d.generic)
      ? "general"
      : same(s.strategy, d.band)
        ? "band"
        : "other";
  let preset: number | null = null;
  let configured = true;
  if (kind === "general") {
    const c = (await client.readContract({
      address: d.generic,
      abi: genericAbi,
      functionName: "config",
      args: [id],
    })) as { legs: readonly unknown[]; limitWidth: number };
    configured = c.legs.length > 0 || c.limitWidth !== 0;
    if (configured) {
      const now = encoded(c);
      const i = d.presets.findIndex((p) => encoded(decodeAbiParameters(GENERIC_CONFIG, p)[0]) === now);
      preset = i < 0 ? null : i;
    }
  } else if (kind === "adaptive") {
    const c = (await client.readContract({
      address: d.adaptive,
      abi: adaptiveAbi,
      functionName: "config",
      args: [id],
    })) as { horizonSecs: number };
    configured = c.horizonSecs !== 0;
  } else if (kind === "band") {
    const c = (await client.readContract({
      address: d.band,
      abi: bandAbi,
      functionName: "config",
      args: [id],
    })) as { halfTicks: number };
    configured = c.halfTicks !== 0;
  }
  const W = num(s.W);
  const depth = num(BigInt(d.w0)) * W;
  const ranges = s.ranges.map((r) => ({ lo: r.lo, hi: r.hi, L: r.L }));
  const step: Step = !s.active
    ? "closed"
    : !configured
      ? "setup"
      : s.fresh && ranges.length === 0
        ? "place"
        : s.fresh
          ? "start"
          : "running";
  const name =
    kind === "adaptive"
      ? ADAPTIVE.name
      : kind === "band"
        ? BAND.name
        : kind === "other"
          ? same(s.strategy, d.batch)
            ? "Manual trader"
            : "Custom strategy"
          : preset !== null
            ? PRESETS[preset].name
            : configured
              ? "General, own settings"
              : "General-purpose";
  return {
    id,
    curator: s.curator,
    code: s.strategy,
    kind,
    preset,
    name,
    active: s.active,
    fresh: s.fresh,
    step,
    W,
    depth,
    mayHold: depth * nav,
    holds: num(value),
    inPool: ranges.reduce((a, r) => a + rangeValue(r, price), 0),
    ranges,
    bond: num(s.bond),
    bondUnlock: Number(s.bondUnlock),
    tranches: Number(tranches),
    inPositions,
    crashCap,
  };
}

export async function readSnapshot(d: Deployment, me: Address | null): Promise<Snapshot> {
  const hook = { address: d.hook, abi: hookAbi } as const;
  const block = await client.getBlock();
  const [mode, feed, nav, book, mine, cash, due, lastPoke, ids, margin] = await Promise.all([
    client.readContract({ ...hook, functionName: "currentMode" }),
    client.readContract({
      address: d.feed,
      abi: [
        {
          type: "function",
          name: "latest",
          stateMutability: "view",
          inputs: [],
          outputs: [{ type: "uint160" }, { type: "uint256" }],
        },
      ] as const,
      functionName: "latest",
    }),
    client.readContract({ ...hook, functionName: "bookNav", args: [0] }),
    client.readContract({ ...hook, functionName: "getBook", args: [0] }),
    me ? client.readContract({ ...hook, functionName: "unitsOf", args: [0, me] }) : Promise.resolve(0n),
    me
      ? client.readContract({ address: d.token1, abi: tokenAbi, functionName: "balanceOf", args: [me] })
      : Promise.resolve(0n),
    client.readContract({ ...hook, functionName: "pokeDue" }),
    client.readContract({ ...hook, functionName: "lastPoke" }),
    client.readContract({ ...hook, functionName: "liveSleeves" }),
    client.readContract({ ...hook, functionName: "marginS2" }),
  ]);
  const price = sqrtToPrice(feed[0]);
  const live = await Promise.all(ids.map((id) => readStrategy(d, id, num(nav), price)));
  live.sort((a, b) => a.id - b.id);
  return {
    block: block.number,
    time: Number(block.timestamp),
    mode: Number(mode),
    price,
    nav: num(nav),
    navWei: nav,
    units: book.units,
    reserveL: book.reserveL,
    myUnits: mine as bigint,
    myCash: cash as bigint,
    pokeDue: due,
    lastPoke: Number(lastPoke),
    margin: {
      s2: (margin as readonly [bigint, bigint])[0],
      bars: Number((margin as readonly [bigint, bigint])[1]),
      max: BigInt(d.marginMaxS2),
    },
    live,
  };
}

export async function readAdaptive(d: Deployment, id: number): Promise<AdaptiveNow> {
  const a = { address: d.adaptive, abi: adaptiveAbi, args: [id] } as const;
  const [st, regime, half, swing] = await Promise.all([
    client.readContract({ ...a, functionName: "state" }),
    client.readContract({ ...a, functionName: "regimeNow" }),
    client.readContract({ ...a, functionName: "halfNow" }),
    client.readContract({ ...a, functionName: "sigma" }),
  ]);
  const s = st as { lean: number; quotedAt: number };
  return {
    regime: Number(regime),
    lean: s.lean / 10_000,
    half: Number(half),
    swing: Number(swing),
    quoted: Number(s.quotedAt) !== 0,
  };
}
