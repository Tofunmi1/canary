// a recorded day on the local chain, drawn: the pool's own price walking tick by tick, the feed it is measured
// against, where each strategy's liquidity sat, and what its record allowed. no chain needed: the frames are the
// file app/export.sh writes when the day is run. every number in here comes from that file, none is drawn by hand
import { useEffect, useMemo, useState } from "react";
import { loadDays, loadRun, type DayInfo, type Run } from "../data";
import { clock, hourTicks, money } from "../format";
import { useWidth } from "../useWidth";
import { Select } from "../ui/Select";

const PRICE_H = 300;
const GAP = 26;
const ROW_H = 76;
const AXIS = 24;
const LEFT = 126;
const RIGHT = 64;
const STEP_MS = 60;
const START_SHARE = 0.01; // a new strategy starts at 1% of the fund in this setup

type Block = { id: number; from: number; to: number; lo: number; hi: number };

// one block for as long as a range stays where it is, across the whole day, so playback only has to clip
function blocks(run: Run): Block[] {
  const out: Block[] = [];
  let open = new Map<string, Block>();
  for (let i = 0; i < run.frames.length; i++) {
    const f = run.frames[i];
    const next = run.frames[i + 1]?.time ?? f.time;
    const still = new Map<string, Block>();
    for (const s of f.sleeves) {
      for (const r of s.ranges) {
        const key = `${s.id}:${r.lo}:${r.hi}`;
        let b = open.get(key);
        if (b) b.to = next;
        else out.push((b = { id: s.id, from: f.time, to: next, lo: r.lo, hi: r.hi }));
        still.set(key, b);
      }
    }
    open = still;
  }
  return out;
}

const moveLabel = (m: number) => {
  const p = Math.abs(m * 100).toFixed(1);
  return m < 0 ? `ETH fell ${p}%` : `ETH rose ${p}%`;
};
// a range day: ETH ended within 1% of where it started and its high to low was 4% or less. the rule was fixed before looking
const isRange = (d: DayInfo) => Math.abs(d.move) <= 0.01 && (d.range ?? 1) <= 0.04;

export function DayTape() {
  const [box, width] = useWidth<HTMLDivElement>();
  const [days, setDays] = useState<DayInfo[]>([]);
  const [day, setDay] = useState<number | null>(null);
  const [run, setRun] = useState<Run | null>(null);
  const [at, setAt] = useState(0);
  const [playing, setPlaying] = useState(false);
  const [seen, setSeen] = useState(false);

  const reduce = useMemo(
    () => typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches,
    [],
  );

  useEffect(() => {
    loadDays().then(
      (d) => {
        setDays(d);
        setDay((now) => now ?? d.find(isRange)?.day ?? d[0]?.day ?? null);
      },
      () => {},
    );
  }, []);

  useEffect(() => {
    if (day === null) return;
    let stale = false;
    loadRun(day).then(
      (r) => {
        if (stale) return;
        setRun(r);
        setAt(reduce ? r.frames.length - 1 : 0);
      },
      () => {},
    );
    return () => {
      stale = true;
    };
  }, [day, reduce]);

  // the first time it is on screen, play once. after that it only moves when asked
  useEffect(() => {
    if (!box.current) return;
    const io = new IntersectionObserver(
      ([e]) => {
        if (!e.isIntersecting) return;
        setSeen(true);
        io.disconnect();
      },
      { threshold: 0.25 },
    );
    io.observe(box.current);
    return () => io.disconnect();
  }, [box]);

  useEffect(() => {
    if (!seen || !run || reduce) return;
    setPlaying(true);
  }, [seen, run, reduce]);

  // play once, then stop: the last frame is the one worth reading
  useEffect(() => {
    if (!playing || !run) return;
    if (at >= run.frames.length - 1) {
      setPlaying(false);
      return;
    }
    const id = setTimeout(() => setAt(at + 1), STEP_MS);
    return () => clearTimeout(id);
  }, [playing, run, at]);

  const shape = useMemo(() => (run ? blocks(run) : []), [run]);

  if (!run) return <div ref={box} className="tape" aria-busy="true" />;

  const frames = run.frames;
  const now = frames[at];
  const t0 = frames[0].time;
  const t1 = frames.at(-1)!.time;
  // below this the day is unreadable: on a phone the chart keeps its shape and scrolls sideways instead
  const cw = Math.max(620, width);
  const plotW = cw - LEFT - RIGHT;
  const bottom = PRICE_H + GAP + ROW_H * run.strategies.length;
  const height = bottom + AXIS;

  const prices = frames.flatMap((f) => [f.price, f.pool]);
  const min = Math.min(...prices);
  const max = Math.max(...prices);
  const pad = Math.max((max - min) * 0.12, max * 0.004);
  const lo = min - pad;
  const hi = max + pad;
  const y = (p: number) => ((hi - Math.min(hi, Math.max(lo, p))) / (hi - lo)) * PRICE_H;
  const x = (t: number) => LEFT + ((t - t0) / (t1 - t0)) * plotW;

  // what a sleeve was allowed, as a share of the fund. the row scale is shared so the three can be compared
  const share = (i: number, id: number) => {
    const f = frames[i];
    return (f.sleeves.find((s) => s.id === id)?.allowed ?? 0) / f.fund.nav;
  };
  const topShare = Math.max(START_SHARE, ...run.strategies.map((s) => share(at, s.id))) * 1.08;

  const poolPath = (() => {
    let d = "";
    for (let i = 0; i <= at; i++) {
      const f = frames[i];
      d += i === 0 ? `M${x(f.time).toFixed(1)},${y(f.pool).toFixed(1)}` : `H${x(f.time).toFixed(1)}V${y(f.pool).toFixed(1)}`;
    }
    return d;
  })();
  const feedPath = frames
    .slice(0, at + 1)
    .map((f, i) => `${i ? "L" : "M"}${x(f.time).toFixed(1)},${y(f.price).toFixed(1)}`)
    .join("");

  const gapBp = ((now.pool - now.price) / now.price) * 10_000;
  const side = Math.abs(gapBp) < 0.05 ? "level with the feed" : `${Math.abs(gapBp).toFixed(1)} bp ${gapBp < 0 ? "under" : "over"} the feed`;

  return (
    <div className="tape" ref={box}>
      <div className="tape-head">
        <div className="tape-when">
          <b>{clock(now.time)} UTC</b> · pool {money(now.pool, 2)} · feed {money(now.price, 2)} · {side}
        </div>
        <div className="tape-controls">
          {days.length > 1 && (
            <label>
              <span className="sr">Recorded day</span>
              <Select
                label="Recorded day"
                value={day ?? 0}
                onChange={setDay}
                options={[
                  ...days.filter(isRange).map((d) => ({ value: d.day, label: `Day ${d.day}: ${moveLabel(d.move)}`, group: "Range days: ETH went nowhere" })),
                  ...days.filter((d) => !isRange(d)).map((d) => ({ value: d.day, label: `Day ${d.day}: ${moveLabel(d.move)}`, group: "Trend days: ETH moved" })),
                ]}
              />
            </label>
          )}
          <button className="tape-play" onClick={() => setPlaying(!playing)} aria-label={playing ? "Pause" : "Play"}>
            {playing ? "Pause" : at >= frames.length - 1 ? "Play again" : "Play"}
          </button>
        </div>
      </div>

      <div className="tape-scroll">
      <svg
        width={cw}
        height={height}
        role="img"
        aria-label={`A recorded day: the pool price, the outside feed, each strategy's ranges and what its record allowed. At ${clock(now.time)} the pool price is ${money(now.pool, 2)} against a feed of ${money(now.price, 2)}.`}
        onPointerMove={(e) => {
          const px = e.clientX - e.currentTarget.getBoundingClientRect().left;
          const t = t0 + (Math.min(plotW, Math.max(0, px - LEFT)) / plotW) * (t1 - t0);
          let best = 0;
          for (let i = 0; i < frames.length; i++) if (Math.abs(frames[i].time - t) < Math.abs(frames[best].time - t)) best = i;
          if (best !== at) {
            setPlaying(false);
            setAt(best);
          }
        }}
      >
        <defs>
          <clipPath id="tape-plot">
            <rect x={LEFT} width={plotW} height={bottom} />
          </clipPath>
        </defs>

        {[0, 1, 2, 3].map((i) => {
          const p = lo + ((hi - lo) * (i + 0.5)) / 4;
          return (
            <g key={p}>
              <line className="tape-grid" x1={LEFT} x2={LEFT + plotW} y1={y(p)} y2={y(p)} />
              <text className="tape-axis" x={LEFT + plotW + 8} y={y(p) + 4}>
                {money(p)}
              </text>
            </g>
          );
        })}

        <g clipPath="url(#tape-plot)">
          {shape.map((b, i) => {
            if (b.from > now.time) return null;
            const x1 = x(b.from);
            const x2 = x(Math.min(b.to, now.time));
            if (x2 - x1 < 0.4) return null;
            const colour = run.strategies.find((s) => s.id === b.id)?.color ?? "#9fb5b4";
            return (
              <g key={i}>
                <rect x={x1} y={y(b.hi)} width={x2 - x1} height={Math.max(1, y(b.lo) - y(b.hi))} fill={colour} opacity="0.06" />
                <rect x={x1} y={y(b.hi)} width={x2 - x1} height="1" fill={colour} opacity="0.5" />
                <rect x={x1} y={y(b.lo) - 1} width={x2 - x1} height="1" fill={colour} opacity="0.5" />
              </g>
            );
          })}
          <path className="tape-feed" d={feedPath} />
          <path className="tape-pool" d={poolPath} />
          <circle className="tape-now" cx={x(now.time)} cy={y(now.pool)} r="4" />
          <line className="tape-headline" x1={x(now.time)} x2={x(now.time)} y1="0" y2={bottom} />
        </g>

        {run.strategies.map((s, i) => {
          const top = PRICE_H + GAP + i * ROW_H;
          const base = top + ROW_H - 12;
          const usable = ROW_H - 26;
          const h = (v: number) => (Math.min(v, topShare) / topShare) * usable;
          const values = frames.slice(0, at + 1).map((_, k) => share(k, s.id));
          let d = `M${x(frames[0].time).toFixed(1)},${base.toFixed(1)}`;
          values.forEach((v, k) => {
            d += `V${(base - h(v)).toFixed(1)}H${x(frames[k].time).toFixed(1)}`;
          });
          const last = values.at(-1) ?? 0;
          const first = values[0] ?? 0;
          return (
            <g key={s.id}>
              <rect x={LEFT} y={top - 4} width={plotW} height={ROW_H - 4} fill="#0f1c1f" />
              <line className="tape-rule" x1={LEFT} x2={LEFT + plotW} y1={base} y2={base} />
              <line
                className="tape-start"
                x1={LEFT}
                x2={LEFT + plotW}
                y1={base - h(START_SHARE)}
                y2={base - h(START_SHARE)}
              />
              <path d={`${d}V${base}H${x(frames[0].time).toFixed(1)}Z`} fill={s.color} opacity="0.12" />
              <path d={d} fill="none" stroke={s.color} strokeWidth="2" />
              <text className="tape-name" x="0" y={top + 20}>
                {s.name}
              </text>
              <text className="tape-axis" x="0" y={top + 44}>
                {(first * 100).toFixed(2)}% →
              </text>
              <text className="tape-value" x="52" y={top + 44} style={{ fill: s.color }}>
                {(last * 100).toFixed(2)}%
              </text>
            </g>
          );
        })}

        {hourTicks(t0, t1, 4).map((t) => (
          <text key={t} className="tape-axis" x={x(t)} y={height - 6} textAnchor="middle">
            {clock(t)}
          </text>
        ))}
      </svg>
      </div>

      <div className="tape-foot">
        <input
          type="range"
          min={0}
          max={frames.length - 1}
          value={at}
          aria-label="Where in the recorded day"
          onChange={(e) => {
            setPlaying(false);
            setAt(Number(e.target.value));
          }}
        />
        <p className="tape-key">
          <span>
            <i className="key pool" /> the pool's price, in steps
          </span>
          <span>
            <i className="key feed" /> the outside feed
          </span>
          <span>
            <i className="key band" /> where a strategy had liquidity
          </span>
          <span>
            <i className="key limit" /> one row per strategy: what its record allowed
          </span>
          <span>
            <i className="key start" /> where every strategy started
          </span>
        </p>
        <p className="tape-note">
          One real day of the Uniswap USDC/ETH 0.05% pool: every swap that happened, replayed through the real Canary
          contracts, with a check every hour. The pool's price moves in ticks because that is how the pool stores it;
          the feed does not. The gap between them is what a trader can take, and the fee they pay is what a strategy
          earns. The three rows are the only thing a check changes: the share of the fund a record allows. On the trend
          days every limit fell. On the range days they moved less, and on one of them a limit grew a little.
        </p>
      </div>
    </div>
  );
}
