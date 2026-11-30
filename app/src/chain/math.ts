// plain numbers for showing things. nothing here decides anything, the contracts do
export const E18 = 1e18;
export const num = (x: bigint) => Number(x) / E18;

export const tickPrice = (tick: number) => Math.pow(1.0001, tick);
export const sqrtToPrice = (s: bigint) => (Number(s) / 2 ** 96) ** 2;

export type Range = { lo: number; hi: number; L: bigint };

// what a range is worth in tUSDC if the price is p
export function rangeValue(r: Range, p: number) {
  const a = Math.sqrt(tickPrice(r.lo));
  const b = Math.sqrt(tickPrice(r.hi));
  const s = Math.min(b, Math.max(a, Math.sqrt(p)));
  const L = num(r.L);
  return L * (1 / s - 1 / b) * p + L * (s - a);
}

export const short = (a: string) => a.slice(0, 6) + "…" + a.slice(-4);
export const same = (a?: string | null, b?: string | null) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
