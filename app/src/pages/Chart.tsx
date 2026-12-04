// price with the strategy's ranges and moves, and under it (same clock, own scale) what its record allowed
import { useState } from "react";
import type { Past } from "../chain/history";
import { clock, hourTicks } from "../format";
import { useWidth } from "../useWidth";

type Props = {
  past: Past;
  prices: { time: number; price: number }[];
  now: { time: number; price: number };
  start: number; // the fund's starting share
};

const PRICE_H = 280;
const RECORD_H = 86;
const GAP = 34;
const RIGHT = 62;

export function Chart({ past, prices, now, start }: Props) {
  const [box, width] = useWidth<HTMLDivElement>();
  const [at, setAt] = useState<number | null>(null);
  const [whole, setWhole] = useState(false);
  const plot = width - RIGHT;
  const t1 = Math.max(past.closed ?? now.time, past.opened + 600);
  // at least an hour of price, so a strategy opened a moment ago still has a line to sit on
  const first = Math.min(past.opened, t1 - 3600);
  // the clock on a local chain jumps an hour at a time, so a long history squeezes what just happened into the last few
  // pixels. show the last 12 hours unless asked for everything
  const WINDOW = 12 * 3600;
  const canNarrow = t1 - first > WINDOW * 1.5;
  const t0 = whole || !canNarrow ? first : t1 - WINDOW;
  const before = prices.filter((p) => p.time <= t0).at(-1);
  const line = [
    ...(before ? [{ time: t0, price: before.price }] : []),
    ...prices.filter((p) => p.time > t0 && p.time <= t1),
    ...(past.closed ? [] : [now]),
  ];
  if (!line.length) line.push(now);

  // the price sets the scale. very wide ranges just run off the edge
  const min = Math.min(...line.map((p) => p.price));
  const max = Math.max(...line.map((p) => p.price));
  const pad = Math.max((max - min) * 0.5, max * 0.02);
  const lo = min - pad;
  const hi = max + pad;
  const x = (t: number) => ((t - t0) / (t1 - t0)) * plot;
  const y = (p: number) => ((hi - Math.min(hi, Math.max(lo, p))) / (hi - lo)) * PRICE_H;

  const densest = Math.max(1, ...past.spans.map((s) => Number(s.L)));

  const record = [{ time: past.opened, share: start }, ...past.checks.map((c) => ({ time: c.time, share: start * c.after }))];
  const top = Math.max(start * 1.25, ...record.map((r) => r.share * 1.15));
  const ry = (s: number) => PRICE_H + GAP + RECORD_H - (s / top) * RECORD_H;
  const steps =
    record.map((r, i) => (i ? `H${x(r.time)}V${ry(r.share)}` : `M${x(r.time)},${ry(r.share)}`)).join("") + `H${x(t1)}`;

  const span = t1 - t0;
  const ticks = hourTicks(t0, t1, span > 40 * 3600 ? 12 : span > 18 * 3600 ? 6 : span > 8 * 3600 ? 3 : 1);
  const pointed = at === null ? null : line.reduce((a, p) => (Math.abs(p.time - at) < Math.abs(a.time - at) ? p : a));
  const held = pointed ? (record.filter((r) => r.time <= pointed.time).at(-1)?.share ?? 0) : 0;
  const height = PRICE_H + GAP + RECORD_H + 24;

  return (
    <div ref={box} className="chart">
      {canNarrow && (
        <div className="chart-range" role="group" aria-label="Time shown">
          <button type="button" aria-pressed={!whole} onClick={() => setWhole(false)}>
            Last 12 hours
          </button>
          <button type="button" aria-pressed={whole} onClick={() => setWhole(true)}>
            Whole history
          </button>
        </div>
      )}
      <p className="readout" aria-live="off">
        {pointed
          ? `${clock(pointed.time)}  tETH $${pointed.price.toFixed(0)}, allowed ${(held * 100).toFixed(2)}% of the fund`
          : "Bands: its price ranges, brighter where more is packed in. Marks under the price: its own moves."}
      </p>
      <svg
        width={width}
        height={height}
        role="img"
        aria-label="Price, the strategy's ranges and moves, and what its record allowed over time. The timeline below lists every event."
        onPointerLeave={() => setAt(null)}
        onPointerMove={(e) => {
          const px = e.clientX - e.currentTarget.getBoundingClientRect().left;
          setAt(t0 + (Math.min(plot, Math.max(0, px)) / plot) * (t1 - t0));
        }}
      >
        {Array.from({ length: 4 }, (_, i) => lo + ((hi - lo) * (i + 0.5)) / 4).map((p) => (
          <g key={p}>
            <line className="grid" x1={0} x2={plot} y1={y(p)} y2={y(p)} />
            <text className="axis" x={plot + 8} y={y(p) + 4}>
              ${p.toFixed(0)}
            </text>
          </g>
        ))}
        {past.spans.map((s, i) => {
          const a = 1.0001 ** s.lo;
          const b = 1.0001 ** s.hi;
          if (b < lo || a > hi) return null;
          return (
            <rect
              key={i}
              className="held"
              style={{ fillOpacity: 0.05 + 0.32 * Math.sqrt(Number(s.L) / densest) }}
              x={x(s.from)}
              width={Math.max(1.5, x(s.to ?? t1) - x(s.from))}
              y={y(b)}
              height={Math.max(1.5, y(a) - y(b))}
            />
          );
        })}
        <path className="price" d={line.map((p, i) => `${i ? "L" : "M"}${x(p.time)},${y(p.price)}`).join("")} />
        {past.moves.map((t, i) => (
          <path key={i} className="move-mark" d={`M${x(t)},${PRICE_H + 3}l5,9h-10z`} />
        ))}
        <text className="axis" x={0} y={PRICE_H + GAP - 6}>
          Allowed by its record, share of the fund
        </text>
        <line className="start" x1={0} x2={plot} y1={ry(start)} y2={ry(start)} />
        <text className="axis" x={plot + 8} y={ry(start) + 4}>
          {(start * 100).toFixed(2)}%
        </text>
        <line className="grid" x1={0} x2={plot} y1={ry(0)} y2={ry(0)} />
        <path className="record" d={steps} />
        {Math.abs(record.at(-1)!.share - start) > 0.00005 && (
          <text className="axis" x={plot + 8} y={ry(record.at(-1)!.share) + 4}>
            {(record.at(-1)!.share * 100).toFixed(2)}%
          </text>
        )}
        {ticks.map((t) => (
          <text key={t} className="axis" x={x(t)} y={height - 6} textAnchor="middle">
            {clock(t)}
          </text>
        ))}
        {pointed && (
          <>
            <line className="cross" x1={x(pointed.time)} x2={x(pointed.time)} y1={0} y2={ry(0)} />
            <circle className="price-now" cx={x(pointed.time)} cy={y(pointed.price)} r={4} />
          </>
        )}
      </svg>
    </div>
  );
}
