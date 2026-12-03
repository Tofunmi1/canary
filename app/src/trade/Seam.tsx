// the market, cut open. left: price over time. right: on the SAME price axis, how deep the pool is at each price
// and whose money it is. a trade or a range is drawn straight across both
import { useRef, useState, type PointerEvent } from "react";
import { at, OWNER_NAME, OWNERS, total, type Mix, type Owner, type Slab } from "../chain/liquidity";
import { clock } from "../format";
import { useWidth } from "../useWidth";

export const OWNER_COLOR: Record<Owner, string> = {
  strategies: "#b38a00",
  reserve: "#3987e5",
  yours: "#d55181",
  others: "#3c5358",
};

export const dollars = (p: number) => "$" + p.toLocaleString("en-US", { maximumFractionDigits: p < 100 ? 2 : 0 });
export const parts = (m: Mix) => {
  const all = total(m) || 1;
  return OWNERS.filter((o) => m[o] > 0).map((o) => ({ owner: o, share: m[o] / all }));
};
export const onePlace = (share: number) => (share < 0.001 ? "under 0.1%" : (share * 100).toFixed(1) + "%");

type Props = {
  history: { time: number; price: number }[];
  now: { time: number; price: number };
  all: Slab[];
  lo: number; // the prices on show
  hi: number;
  band?: { from: number; to: number; label: string }; // a trade's path, or a range
  onDrag?: (edge: "from" | "to", price: number) => void; // makes the band's two edges movable
};

const H = 420;
const AXIS = 62;
const SLICES = 70;

export function Seam({ history, now, all, lo, hi, band, onDrag }: Props) {
  const [box, width] = useWidth<HTMLDivElement>();
  const [pointed, setPointed] = useState<number | null>(null);
  // other providers are most of the pool and would swamp everything, so they start out hidden. the line under the
  // chart always says their true share
  const [canaryOnly, setCanaryOnly] = useState(true);
  const dragging = useRef<"from" | "to" | null>(null);
  const svg = useRef<SVGSVGElement>(null);

  const deep = Math.round(Math.min(230, Math.max(96, width * 0.3)));
  const plot = Math.max(120, width - deep - AXIS);
  const y = (p: number) => ((hi - p) / (hi - lo)) * H;
  const clamp = (v: number) => Math.min(H, Math.max(0, v));
  const priceAt = (clientY: number) => hi - ((clientY - svg.current!.getBoundingClientRect().top) / H) * (hi - lo);

  const line = [...history.slice(-400), now];
  const t0 = line[0].time;
  const x = (t: number) => ((t - t0) / Math.max(1, now.time - t0)) * (plot - 6);

  const shown = OWNERS.filter((o) => !(canaryOnly && o === "others"));
  const slices = Array.from({ length: SLICES }, (_, i) => {
    const price = lo + ((i + 0.5) / SLICES) * (hi - lo);
    return { price, mix: at(all, price) };
  });
  const most = Math.max(1e-9, ...slices.map((s) => shown.reduce((a, o) => a + s.mix[o], 0)));
  const here = at(all, pointed ?? now.price);

  const move = (e: PointerEvent) => {
    const p = priceAt(e.clientY);
    if (dragging.current && onDrag) onDrag(dragging.current, p);
    setPointed(Math.min(hi, Math.max(lo, p)));
  };

  const hours = Array.from({ length: 4 }, (_, i) => t0 + ((now.time - t0) * (i + 0.5)) / 4);
  const rows = Array.from({ length: 5 }, (_, i) => lo + ((hi - lo) * (i + 0.5)) / 5);

  return (
    <div className="seam" ref={box}>
      <svg
        ref={svg}
        width={width}
        height={H + 22}
        role="img"
        aria-label={`Price over time and pool depth by price. The price is ${dollars(now.price)}.${band ? ` ${band.label}.` : ""}`}
        onPointerMove={move}
        onPointerUp={() => (dragging.current = null)}
        onPointerLeave={() => {
          dragging.current = null;
          setPointed(null);
        }}
      >
        {rows.map((p) => (
          <g key={p}>
            <line className="grid" x1={0} x2={width} y1={y(p)} y2={y(p)} />
            {Math.abs(y(p) - y(now.price)) > 18 && (
              <text className="axis" x={plot + AXIS / 2} y={y(p) - 3} textAnchor="middle">
                {dollars(p)}
              </text>
            )}
          </g>
        ))}

        {band && (
          <rect
            className="band-fill"
            x={0}
            width={width}
            y={clamp(y(Math.max(band.from, band.to)))}
            height={Math.max(1, clamp(y(Math.min(band.from, band.to))) - clamp(y(Math.max(band.from, band.to))))}
          />
        )}

        {slices.map((s, i) => {
          let from = plot + AXIS;
          return (
            <g key={i}>
              {shown.map((o) => {
                const w = (s.mix[o] / most) * (deep - 2);
                if (w <= 0) return null;
                const bar = (
                  <rect
                    key={o}
                    x={from}
                    y={y(s.price) - H / SLICES / 2}
                    width={Math.max(0.8, w)}
                    height={H / SLICES - 1}
                    fill={OWNER_COLOR[o]}
                  />
                );
                from += w;
                return bar;
              })}
            </g>
          );
        })}

        <path className="price" d={line.map((p, i) => `${i ? "L" : "M"}${x(p.time).toFixed(1)},${clamp(y(p.price)).toFixed(1)}`).join("")} />
        <line className="now-line" x1={0} x2={width} y1={y(now.price)} y2={y(now.price)} />
        <circle className="price-now" cx={x(now.time)} cy={y(now.price)} r={4.5} />
        <g transform={`translate(${plot + 2},${clamp(y(now.price)) - 10})`}>
          <rect className="now-tag" width={AXIS - 4} height={20} />
          <text className="now-text" x={(AXIS - 4) / 2} y={14} textAnchor="middle">
            {dollars(now.price)}
          </text>
        </g>

        {band &&
          (["from", "to"] as const).map((edge) => {
            const p = band[edge];
            if (p < lo || p > hi) return null;
            if (!onDrag) return edge === "to" ? <line key={edge} className="band-edge" x1={0} x2={width} y1={y(p)} y2={y(p)} /> : null;
            return (
              <g
                key={edge}
                className="handle"
                onPointerDown={(e) => {
                  dragging.current = edge;
                  svg.current!.setPointerCapture(e.pointerId);
                }}
              >
                <line className="band-edge" x1={0} x2={width} y1={y(p)} y2={y(p)} />
                <rect className="grip-hit" x={0} width={width} y={y(p) - 11} height={22} />
                <rect className="grip" x={plot / 2 - 30} width={60} y={y(p) - 7} height={14} rx={3} />
                <path className="grip-lines" d={`M${plot / 2 - 8},${y(p) - 2}h16M${plot / 2 - 8},${y(p) + 2}h16`} />
              </g>
            );
          })}

        {pointed !== null && <line className="cross" x1={0} x2={width} y1={y(pointed)} y2={y(pointed)} />}
        {hours.map((t) => (
          <text key={t} className="axis" x={x(t)} y={H + 16} textAnchor="middle">
            {clock(t)}
          </text>
        ))}
        <text className="axis" x={plot + AXIS} y={H + 16}>
          {canaryOnly ? "Canary + yours" : "Whole pool"}
        </text>
      </svg>

      {band && <p className="band-label">{band.label}</p>}
      <div className="seam-key">
        <p aria-live="off">
          <b>
            {pointed === null ? "At today's price" : `At ${dollars(pointed)}`}:
          </b>{" "}
          {parts(here).length === 0 && "nobody has money here"}
          {parts(here).map((p) => (
            <span key={p.owner}>
              <i style={{ background: OWNER_COLOR[p.owner] }} />
              {OWNER_NAME[p.owner]} {onePlace(p.share)}
            </span>
          ))}
        </p>
        <div className="seam-view" role="group" aria-label="What the depth shows">
          <button type="button" aria-pressed={canaryOnly} onClick={() => setCanaryOnly(true)}>
            Canary and yours
          </button>
          <button type="button" aria-pressed={!canaryOnly} onClick={() => setCanaryOnly(false)}>
            Whole pool
          </button>
        </div>
      </div>
    </div>
  );
}
