// two real records side by side. left: the three strategies on the ETH day we recorded, all of them lose the limit.
// right: the ladder, a static band and a tighter band on 179 days of real USDC/USDT swaps, scored with the contract's
// rule offline. the numbers are in public/data/records.json, written from research/stable-v2/score_run.py and the day file
import { useEffect, useState } from "react";

type Series = { name: string; values: number[]; color?: string };
type Data = {
  eth: { hours: number; series: Series[] };
  stable: { days: number; periodHours: number; series: Series[] };
};

const W = 560;
const H = 330;
const M = { l: 58, r: 112, t: 20, b: 44 };

function Chart(props: {
  series: Series[];
  colors: string[];
  yMin: number;
  yMax: number;
  ticks: number[];
  fmt: (v: number) => string;
  base: number;
  baseLabel: string;
  xStart: string;
  xEnd: string;
  labelBelowRight?: boolean; // where the lines crowd the baseline at the start, the label goes to the free end
}) {
  const { series, colors, yMin, yMax, ticks, fmt, base, baseLabel, xStart, xEnd, labelBelowRight } = props;
  const n = series[0].values.length;
  const x = (i: number) => M.l + (i / (n - 1)) * (W - M.l - M.r);
  const y = (v: number) => M.t + (1 - (v - yMin) / (yMax - yMin)) * (H - M.t - M.b);
  // keep the end labels apart when two lines finish close together
  const ends = series.map((s, i) => ({ i, y: y(s.values[n - 1]) })).sort((a, b) => a.y - b.y);
  for (let k = 1; k < ends.length; k++) if (ends[k].y - ends[k - 1].y < 17) ends[k].y = ends[k - 1].y + 17;
  const labelY = new Map(ends.map((e) => [e.i, e.y]));
  return (
    <svg viewBox={`0 0 ${W} ${H}`} role="img" className="rec-svg">
      {ticks.map((t) => (
        <g key={t}>
          <line x1={M.l} x2={W - M.r} y1={y(t)} y2={y(t)} className={t === base ? "rec-base" : "rec-grid"} />
          <text x={M.l - 8} y={y(t) + 4} textAnchor="end">
            {fmt(t)}
          </text>
        </g>
      ))}
      <text x={labelBelowRight ? W - M.r - 4 : M.l + 6} y={labelBelowRight ? y(base) + 16 : y(base) - 7} textAnchor={labelBelowRight ? "end" : "start"} className="rec-baselabel">
        {baseLabel}
      </text>
      <line x1={M.l} x2={M.l} y1={M.t} y2={H - M.b} className="rec-axis" />
      <line x1={M.l} x2={W - M.r} y1={H - M.b} y2={H - M.b} className="rec-axis" />
      <text x={M.l} y={H - 14}>
        {xStart}
      </text>
      <text x={W - M.r} y={H - 14} textAnchor="end">
        {xEnd}
      </text>
      {series.map((s, i) => (
        <g key={s.name}>
          <polyline
            fill="none"
            stroke={colors[i]}
            strokeWidth={i === 0 && series.length === 3 && colors[0] === "#ffd21f" ? 3.6 : 2.6}
            strokeLinejoin="round"
            strokeLinecap="round"
            points={s.values.map((v, k) => `${x(k).toFixed(1)},${y(v).toFixed(1)}`).join(" ")}
          />
          <circle cx={x(n - 1)} cy={y(s.values[n - 1])} r={4.5} fill={colors[i]} />
          <text x={W - M.r + 12} y={(labelY.get(i) ?? 0) + 4} fill={colors[i]} className="rec-end">
            {fmt(s.values[n - 1])}
          </text>
        </g>
      ))}
    </svg>
  );
}

export function Records() {
  const [d, setD] = useState<Data | null>(null);
  useEffect(() => {
    fetch(import.meta.env.BASE_URL + "data/records.json")
      .then((r) => r.json())
      .then(setD)
      .catch(() => setD(null));
  }, []);
  if (!d) return null;
  const eth = d.eth.series;
  const st = d.stable.series;
  return (
    <div className="rec">
      <figure>
        <figcaption>
          <h3>One ETH day: every limit fell</h3>
          <p>
            Three strategies on a recorded day on our test chain. ETH rose 2.5%. None beat the reserve (a plain full range
            position), so each check lowered the limit. {eth.map((s) => `${s.name} ${s.values[s.values.length - 1].toFixed(2)}%`).join(", ")}.
          </p>
        </figcaption>
        <Chart
          series={eth}
          colors={["#74c0fc", "#ffa94d", "#f783ac"]}
          yMin={0.5}
          yMax={1.05}
          ticks={[0.6, 0.8, 1.0]}
          fmt={(v) => v.toFixed(2) + "%"}
          base={1.0}
          baseLabel="the start: 1.00% of the fund"
          xStart="open"
          xEnd="24 hours"
        />
        <div className="rec-key">
          {eth.map((s, i) => (
            <span key={s.name}>
              <i style={{ background: ["#74c0fc", "#ffa94d", "#f783ac"][i] }} />
              {s.name}
            </span>
          ))}
        </div>
      </figure>
      <figure>
        <figcaption>
          <h3>A pegged pair: a held band's record grew</h3>
          <p>
            179 days of real USDC/USDT swaps (a 1 bp v4 pool), scored with the contract's own rule. One band, opened once and
            never moved: ±10 bp ends at {st[0].values[st[0].values.length - 1].toFixed(2)}x its start, ±20 bp at{" "}
            {st[1].values[st[1].values.length - 1].toFixed(2)}x, and a tight ±5 bp falls to {st[2].values[st[2].values.length - 1].toFixed(2)}x. Width matters, and the score shows it.
          </p>
        </figcaption>
        <Chart
          series={st}
          colors={["#74c0fc", "#ffd21f", "#ff8787"]}
          yMin={0.7}
          yMax={1.3}
          ticks={[0.8, 1.0, 1.2]}
          fmt={(v) => v.toFixed(2) + "x"}
          base={1.0}
          baseLabel="a record of 1.0 = the start"
          labelBelowRight
          xStart="day 0"
          xEnd={`day ${d.stable.days}`}
        />
        <div className="rec-key">
          {st.map((s, i) => (
            <span key={s.name}>
              <i style={{ background: ["#74c0fc", "#ffd21f", "#ff8787"][i] }} />
              {s.name}
            </span>
          ))}
        </div>
      </figure>
      <p className="rec-note">
        The right chart is a replay, not the chain: the contract's score applied offline to real swaps, six hour periods. It is one
        pool and three widths from a small grid, so the best of them is probably overstated until a second pool agrees. We also
        tried a three-layer ladder: its first result was a fee double-count, and corrected it earns the same as one band, so it is not
        shown. Growth is slow because the clip is sized for ETH.
      </p>
    </div>
  );
}
