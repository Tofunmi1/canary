// pick a band width and replay it: the contract's own score applied offline to 179 days of real USDC/USDT swaps (a 1 bp
// v4 pool), six hour periods, one band opened once and never moved. a replay, not the chain. the numbers are in
// public/data/replay.json, written by research/stable-v2/score_run.py. no chain is needed
import { useEffect, useState } from "react";
import { SiteHeader, SiteFooter } from "./SiteBits";

type Width = { final: number; peak: number; low: number; beatShare: number; values: number[] };
type Data = { days: number; pool: string; widths: Record<string, Width> };

const W = 1000;
const H = 420;
const M = { l: 70, r: 130, t: 24, b: 50 };
const YMIN = 0.4;
const YMAX = 1.4;

export function Replay() {
  const [data, setData] = useState<Data | null>(null);
  const [pick, setPick] = useState("10");
  useEffect(() => {
    fetch(import.meta.env.BASE_URL + "data/replay.json")
      .then((r) => r.json())
      .then(setData)
      .catch(() => setData(null));
  }, []);
  if (!data)
    return (
      <div className="landing">
        <SiteHeader title="Pick a band. Replay it on real days." />
        <main>
          <section className="l-band">
            <p className="l-lead">Loading the replay.</p>
          </section>
        </main>
      </div>
    );
  const keys = Object.keys(data.widths).sort((a, b) => Number(a) - Number(b));
  const cur = data.widths[pick];
  const x = (i: number, n: number) => M.l + (i / (n - 1)) * (W - M.l - M.r);
  const y = (v: number) => M.t + (1 - (Math.min(YMAX, Math.max(YMIN, v)) - YMIN) / (YMAX - YMIN)) * (H - M.t - M.b);
  const line = (vals: number[]) => vals.map((v, i) => `${x(i, vals.length).toFixed(1)},${y(v).toFixed(1)}`).join(" ");
  const best = keys.reduce((a, b) => (data.widths[b].final > data.widths[a].final ? b : a));
  return (
    <div className="landing">
      <SiteHeader title="Pick a band. Replay it on real days.">
        <p>
          A band is one range, opened once and never moved. Choose how wide it is and see the record the contract's score would have
          given it over {data.days} real days of USDC/USDT swaps. A record of 1.0 is where it started.
        </p>
      </SiteHeader>
      <main>
        <section className="l-band">
          <h2>Band width</h2>
          <div className="rp-widths" role="group" aria-label="Band width in basis points">
            {keys.map((k) => (
              <button key={k} type="button" aria-pressed={k === pick} className={k === pick ? "on" : ""} onClick={() => setPick(k)}>
                ±{k} bp
              </button>
            ))}
          </div>
          <div className="rp-stats">
            <div>
              <p className="rp-num">{cur.final.toFixed(2)}x</p>
              <p>record at the end</p>
            </div>
            <div>
              <p className="rp-num">{cur.peak.toFixed(2)}x</p>
              <p>highest it reached</p>
            </div>
            <div>
              <p className="rp-num">{cur.low.toFixed(2)}x</p>
              <p>lowest it reached</p>
            </div>
            <div>
              <p className="rp-num">{Math.round(cur.beatShare * 100)}%</p>
              <p>of periods it beat the reserve</p>
            </div>
          </div>
          <svg viewBox={`0 0 ${W} ${H}`} role="img" className="rp-svg" aria-label={`Record of a plus or minus ${pick} basis point band over ${data.days} days, ending at ${cur.final.toFixed(2)}`}>
            {[0.6, 0.8, 1.0, 1.2].map((g) => (
              <g key={g}>
                <line x1={M.l} x2={W - M.r} y1={y(g)} y2={y(g)} className={g === 1 ? "rec-base" : "rec-grid"} />
                <text x={M.l - 10} y={y(g) + 5} textAnchor="end">
                  {g.toFixed(1)}x
                </text>
              </g>
            ))}
            <line x1={M.l} x2={M.l} y1={M.t} y2={H - M.b} className="rec-axis" />
            <line x1={M.l} x2={W - M.r} y1={H - M.b} y2={H - M.b} className="rec-axis" />
            {keys
              .filter((k) => k !== pick)
              .map((k) => (
                <polyline key={k} fill="none" stroke="#9fb5b4" strokeOpacity={0.28} strokeWidth={2} points={line(data.widths[k].values)} />
              ))}
            <polyline fill="none" stroke="#ffd21f" strokeWidth={4.5} strokeLinejoin="round" points={line(cur.values)} />
            <circle cx={x(cur.values.length - 1, cur.values.length)} cy={y(cur.final)} r={6} fill="#ffd21f" />
            <text x={W - M.r + 14} y={y(cur.final) + 6} fill="#ffd21f" className="rec-end">
              {cur.final.toFixed(2)}x
            </text>
            <text x={M.l} y={H - 16}>
              day 0
            </text>
            <text x={W - M.r} y={H - 16} textAnchor="end">
              day {data.days}
            </text>
          </svg>
        </section>

        <section className="l-band">
          <h2>All widths, side by side</h2>
          <p className="l-lead">
            The record at the end for each width. The highest here is ±{best} bp at {data.widths[best].final.toFixed(2)}x, and it falls back
            for the widest band. Choose a bar to see it above.
          </p>
          <div className="rp-bars">
            {keys.map((k) => {
              const v = data.widths[k].final;
              return (
                <button key={k} type="button" className={"rp-bar" + (k === pick ? " on" : "")} onClick={() => setPick(k)} aria-label={`±${k} bp, ${v.toFixed(2)}x`}>
                  <span className="rp-bar-name">±{k} bp</span>
                  <span className="rp-bar-track">
                    <i style={{ width: `${Math.min(100, (v / 1.4) * 100)}%` }} />
                  </span>
                  <span className="rp-bar-val">{v.toFixed(2)}x</span>
                </button>
              );
            })}
          </div>
          <p className="l-note">
            This is a replay, not the chain: the contract's score applied offline to real swaps from one pool, in six hour periods.
            It is one window and nine widths from a small grid, so the best of them is probably overstated until a second pool agrees.
            The clip is sized for ETH, so a record grows slowly on a pegged pair.
          </p>
        </section>
      </main>
      <SiteFooter />
    </div>
  );
}
