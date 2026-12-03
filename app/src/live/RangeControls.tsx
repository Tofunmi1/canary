// choosing a price range: four ready widths, then the pool's own depth chart with your range on it. drag an edge to
// move it. the status line says in plain words whether the range earns today
import { at as depthAt, slabs, total } from "../chain/liquidity";
import { num, tickPrice } from "../chain/math";
import { EDGE, rangeText, SPACING, tickAt, type Pool } from "../chain/trade";
import { money } from "../format";
import { dollars, onePlace, Seam } from "../trade/Seam";
import { windowFor } from "../trade/usePool";
import { useApp } from "./app";

const WIDTHS = [
  ["±2%", 0.02],
  ["±10%", 0.1],
  ["±30%", 0.3],
  ["All prices", null],
] as const;

export type PriceRange = { lo: number; hi: number; preset?: string };

const clampTick = (p: number) => Math.max(-EDGE, Math.min(EDGE, tickAt(p)));
const full = ({ lo, hi }: PriceRange) => lo === -EDGE && hi === EDGE;
const region = ({ lo, hi }: PriceRange, tick: number) => (tick < lo ? 0 : tick >= hi ? 2 : 1);

export function rangeAround(price: number, [preset, width]: (typeof WIDTHS)[number] = WIDTHS[1]): PriceRange {
  const lo = width === null ? -EDGE : Math.min(EDGE - SPACING, clampTick(price * (1 - width)));
  const hi = width === null ? EDGE : Math.max(lo + SPACING, clampTick(price * (1 + width)));
  return { lo, hi, preset };
}

function moveEdge(range: PriceRange, edge: "from" | "to", price: number): PriceRange {
  const tick = clampTick(price);
  return edge === "from"
    ? { lo: Math.min(tick, range.hi - SPACING), hi: range.hi }
    : { lo: range.lo, hi: Math.max(tick, range.lo + SPACING) };
}

type Props = { pool: Pool; range: PriceRange; change: (range: PriceRange) => void; L: bigint | null };

export function RangePicker({ pool, range, change, L }: Props) {
  const { d, history, snap, account } = useApp();
  const spot = pool.price;
  const everything = full(range);
  const lo = tickPrice(range.lo);
  const hi = tickPrice(range.hi);
  const where = region(range, pool.tick);
  const view = windowFor(spot, history.prices, everything ? [] : [lo, hi], 0.14);
  const all = slabs(d, history, account.address);
  const planned = L ? [{ owner: "yours" as const, lo, hi, L: num(L) }] : [];
  const added = L && where === 1 ? num(L) : 0;
  const part = added ? added / (total(depthAt(all, spot)) + added) : 0;

  return (
    <div className="rp">
      <h3>Pick the price range</h3>
      <div className="chips" role="group" aria-label="Ready-made ranges around today's price">
        {WIDTHS.map((preset) => (
          <button key={preset[0]} type="button" aria-pressed={range.preset === preset[0]} onClick={() => change(rangeAround(spot, preset))}>
            {preset[0]}
          </button>
        ))}
      </div>

      <div className="rp-chart">
        <Seam
          history={history.prices}
          now={{ time: snap.time, price: spot }}
          all={[...all, ...planned]}
          lo={view.lo}
          hi={view.hi}
          band={{ from: everything ? view.lo : lo, to: everything ? view.hi : hi, label: rangeText(range.lo, range.hi) }}
          onDrag={everything ? undefined : (edge, p) => change(moveEdge(range, edge, Math.max(view.lo, p)))}
        />
      </div>
      <p className="rp-hint">
        {everything ? "All prices: there are no edges to move." : "Drag the dashed edges to move your range."} Your liquidity is pink.
        {part > 0 && ` It would be ${onePlace(part)} of the active liquidity at ${money(spot, 2)}.`}
      </p>

      <p className={where === 1 ? "rp-says in" : "rp-says out"}>
        {everything
          ? "It earns fees at every price."
          : where === 1
            ? `It earns fees while tETH stays between ${money(lo, 2)} and ${money(hi, 2)}. Today it does.`
            : `Today the price is outside ${rangeText(range.lo, range.hi)}, so you add only ${where === 0 ? "tETH" : "tUSDC"} and earn nothing until the price comes back.`}
      </p>
      {snap.mode !== 2 && Math.abs(spot / snap.price - 1) > 0.01 && (
        <p className="warn">The pool price is away from the outside price ({dollars(snap.price)}). Adding now could cost you.</p>
      )}
    </div>
  );
}
