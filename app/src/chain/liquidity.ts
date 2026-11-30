// whose liquidity sits at which price, and who a trade would be filled by. worked out from the pool's own records
import { type Deployment } from "./core";
import type { History } from "./history";
import { num, same, tickPrice } from "./math";

export type Owner = "strategies" | "reserve" | "yours" | "others";
export const OWNERS: Owner[] = ["strategies", "reserve", "yours", "others"];
export const OWNER_NAME: Record<Owner, string> = {
  strategies: "Strategies",
  reserve: "Fund reserve",
  yours: "Your ranges",
  others: "Other providers",
};

export type Slab = { owner: Owner; lo: number; hi: number; L: number }; // lo, hi are prices

export function slabs(d: Deployment, history: History, me: string | null): Slab[] {
  return history.held.map((h) => {
    let owner: Owner = "others";
    // the hook's strategy positions use small salts (id + 1), everything else of its is the fund's own
    if (same(h.sender, d.hook)) owner = h.salt < 1n << 32n ? "strategies" : "reserve";
    else if (same(h.sender, d.positions) && me && h.salt === BigInt(me)) owner = "yours";
    return { owner, lo: tickPrice(h.lo), hi: tickPrice(h.hi), L: num(h.L) };
  });
}

export type Mix = Record<Owner, number>;
const none = (): Mix => ({ strategies: 0, reserve: 0, yours: 0, others: 0 });

export function at(all: Slab[], price: number): Mix {
  const m = none();
  for (const s of all) if (price >= s.lo && price < s.hi) m[s.owner] += s.L;
  return m;
}
export const total = (m: Mix) => OWNERS.reduce((a, o) => a + m[o], 0);

// as the price travels from one end to the other, each stretch is filled by whoever has liquidity there, in
// proportion. weighted by how much of the incoming token that stretch takes. an estimate: it ignores fees
export function filledBy(all: Slab[], from: number, to: number): Mix {
  const lo = Math.min(from, to);
  const hi = Math.max(from, to);
  const cuts = [lo, hi, ...all.flatMap((s) => [s.lo, s.hi]).filter((p) => p > lo && p < hi)].sort((a, b) => a - b);
  const sum = none();
  for (let i = 0; i + 1 < cuts.length; i++) {
    const [a, b] = [cuts[i], cuts[i + 1]];
    const here = at(all, (a + b) / 2);
    const weight = to > from ? Math.sqrt(b) - Math.sqrt(a) : 1 / Math.sqrt(a) - 1 / Math.sqrt(b);
    for (const o of OWNERS) sum[o] += here[o] * weight;
  }
  let all_ = total(sum);
  if (all_ <= 0) {
    const here = at(all, from);
    all_ = total(here) || 1;
    for (const o of OWNERS) sum[o] = here[o];
  }
  for (const o of OWNERS) sum[o] /= all_;
  return sum;
}
