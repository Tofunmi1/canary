// the shapes test/export/Export.t.sol writes. money = USDC with 6 decimals, turned into dollars on the way in

export type Range = { lo: number; hi: number; value: number; eth: number };
export type SleeveFrame = { id: number; value: number; inPool: number; allowed: number; w: number; ranges: Range[] };
export type Fund = {
  nav: number;
  mine: number;
  mineEth: number;
  mineUsdc: number;
  fullRange: number;
  hold: number;
};
export type Frame = { time: number; price: number; pool: number; fund: Fund; sleeves: SleeveFrame[] };

export type Event =
  | { time: number; id: number; kind: "moved" }
  | { time: number; id: number; kind: "refused"; reason: string }
  | { time: number; id: number; kind: "scored"; x: number; w: number; used: number; behind: number; held: boolean }
  | { time: number; id: number; kind: "fee"; value: number }
  | { time: number; id: number; kind: "funded"; value: number };

export type Strategy = { id: number; name: string; contract: string; color: string };
export type Run = { day: number; start: number; every: number; strategies: Strategy[]; frames: Frame[]; events: Event[] };
export type DayInfo = { day: number; start: number; move: number; range?: number };

// fixed to the strategy, never to its rank. checked with the palette validator on the slate surface
const COLORS = ["#3d8fe0", "#d9701c", "#cf5f9e"];

const usd = (n: number) => n / 1e6;

export async function loadDays(): Promise<DayInfo[]> {
  const r = await fetch(import.meta.env.BASE_URL + "data/days.json", { cache: "no-store" });
  if (!r.ok) throw new Error("no data yet");
  return r.json();
}

export async function loadRun(day: number): Promise<Run> {
  const r = await fetch(`${import.meta.env.BASE_URL}data/day${day}.jsonl`);
  if (!r.ok) throw new Error(`day ${day} is missing`);
  const run: Run = { day, start: 0, every: 3600, strategies: [], frames: [], events: [] };
  for (const line of (await r.text()).split("\n")) {
    if (!line) continue;
    const o = JSON.parse(line);
    if (o.t === "meta") {
      run.start = o.start;
      run.every = o.every;
      run.strategies = o.strategies.map((s: Omit<Strategy, "color">, i: number) => ({ ...s, color: COLORS[i] }));
    } else if (o.t === "frame") {
      run.frames.push(frame(o));
    } else {
      run.events.push(event(o));
    }
  }
  return run;
}

function frame(o: any): Frame {
  const f = o.fund;
  return {
    time: o.time,
    price: usd(o.price),
    pool: usd(o.pool),
    fund: {
      nav: usd(f.nav),
      mine: usd(f.mine),
      mineEth: usd(f.mineEth),
      mineUsdc: usd(f.mineUsdc),
      fullRange: usd(f.fullRange),
      hold: usd(f.hold),
    },
    sleeves: o.sleeves.map((s: any) => ({
      id: s.id,
      value: usd(s.value),
      inPool: usd(s.inPool),
      allowed: usd(s.allowed),
      w: s.w / 1e6,
      ranges: s.ranges.map((g: any) => ({ lo: usd(g.lo), hi: usd(g.hi), value: usd(g.v), eth: usd(g.eth) })),
    })),
  };
}

// scores come as WAD / 1e10, wealth / used / behind as WAD / 1e12
function event(o: any): Event {
  if (o.kind === "scored") {
    return { ...o, x: o.x / 1e8, w: o.w / 1e6, used: o.used / 1e6, behind: o.behind / 1e6 };
  }
  if (o.kind === "fee" || o.kind === "funded") return { ...o, value: usd(o.value) };
  return o;
}
