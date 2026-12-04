// the real market, live. the real Uniswap v4 ETH/USDC pool and the Chainlink ETH/USD feed on Ethereum mainnet, read
// straight from a public node every few seconds. nothing is made up and nothing is stored: if the node can't be
// reached the panel says so. Canary isn't deployed on mainnet, so the two bands are a shadow: where a held band and a
// recentring band would sit as the real price moves (the recentring band is re-placed at 90% of its half width, the
// same rule the example strategy uses). what a strategy's limit does is in the recorded days on the evidence page
import { useEffect, useMemo, useState } from "react";
import { createPublicClient, http, parseAbi } from "viem";
import { mainnet } from "viem/chains";

const RPC = "https://ethereum-rpc.publicnode.com";
const STATE_VIEW = "0x7ffe42c4a5deea5b0fec41c94c136cf115597227" as const; // v4 StateView, mainnet
const POOL_ID = "0x21c67e77068de97969ba93d4aab21826d33ca12bb9f565d8496e8fda8a82ca27" as const; // ETH / USDC 0.05%
const FEED = "0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419" as const; // Chainlink ETH / USD
const stateAbi = parseAbi(["function getSlot0(bytes32 poolId) view returns (uint160 sqrtPriceX96, int24 tick, uint24 protocolFee, uint24 lpFee)"]);
const feedAbi = parseAbi([
  "function latestRoundData() view returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)",
]);
const client = createPublicClient({ chain: mainnet, transport: http(RPC, { batch: true }) });

const STATIC_HALF = 0.01; // the held band: 1% each side of the price when the page opened
const RECENTRE_HALF = 0.005; // the recentring band: 0.5% each side, re-placed at 90% of that
const FENCE_BP = 100; // the pool must stay within 1% of the feed while a strategy acts
const POLL_MS = 8000;
const BACKFILL = { blocks: 100, every: 5 }; // about 20 minutes: the public node serves recent state only

type Sample = { t: number; block: number; pool: number; feed: number; feedAt: number };

async function read(block?: bigint): Promise<Omit<Sample, "t" | "block">> {
  const [slot, round] = await Promise.all([
    client.readContract({ address: STATE_VIEW, abi: stateAbi, functionName: "getSlot0", args: [POOL_ID], blockNumber: block }),
    client.readContract({ address: FEED, abi: feedAbi, functionName: "latestRoundData", blockNumber: block }),
  ]);
  // token0 is ETH (18 decimals), token1 is USDC (6): dollars per ETH = (sqrtP / 2^96)^2 x 10^12
  const pool = (Number(slot[0]) / 2 ** 96) ** 2 * 1e12;
  return { pool, feed: Number(round[1]) / 1e8, feedAt: Number(round[3]) };
}

const usd = (v: number) => "$" + v.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

export function LiveMarket() {
  const [samples, setSamples] = useState<Sample[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [now, setNow] = useState(Date.now());

  useEffect(() => {
    let alive = true;
    let timer: ReturnType<typeof setInterval> | undefined;
    const poll = async () => {
      try {
        const block = Number(await client.getBlockNumber());
        const s = await read(BigInt(block));
        if (!alive) return;
        setError(null);
        setSamples((old) => (old.length && old[old.length - 1].block >= block ? old : [...old, { t: Date.now(), block, ...s }].slice(-400)));
      } catch (e) {
        if (alive) setError(e instanceof Error ? e.message.split("\n")[0] : "the node did not answer");
      }
    };
    const start = async () => {
      try {
        const head = Number(await client.getBlockNumber());
        const blocks: number[] = [];
        for (let b = head - BACKFILL.blocks; b <= head; b += BACKFILL.every) blocks.push(b);
        const past = await Promise.all(blocks.map((b) => read(BigInt(b))));
        if (!alive) return;
        const t0 = Date.now();
        setSamples(past.map((s, i) => ({ t: t0 - (head - blocks[i]) * 12000, block: blocks[i], ...s })));
        setError(null);
      } catch (e) {
        if (alive) setError(e instanceof Error ? e.message.split("\n")[0] : "the node did not answer");
      }
      timer = setInterval(poll, POLL_MS);
    };
    start();
    const tick = setInterval(() => alive && setNow(Date.now()), 1000);
    return () => {
      alive = false;
      if (timer) clearInterval(timer);
      clearInterval(tick);
    };
  }, []);

  const view = useMemo(() => {
    if (samples.length < 2) return null;
    const p0 = samples[0].pool;
    // the recentring band: re-placed whenever the price has moved 90% of its half width from its centre
    const segs: { from: number; to: number; centre: number }[] = [];
    let centre = p0;
    let from = 0;
    samples.forEach((s, i) => {
      if (Math.abs(s.pool - centre) / centre >= RECENTRE_HALF * 0.9) {
        segs.push({ from, to: i, centre });
        centre = s.pool;
        from = i;
      }
    });
    segs.push({ from, to: samples.length - 1, centre });
    const all = [...samples.flatMap((s) => [s.pool, s.feed]), p0 * (1 + STATIC_HALF), p0 * (1 - STATIC_HALF), ...segs.flatMap((g) => [g.centre * (1 + RECENTRE_HALF), g.centre * (1 - RECENTRE_HALF)])];
    const lo = Math.min(...all);
    const hi = Math.max(...all);
    const pad = (hi - lo) * 0.06;
    return { p0, segs, lo: lo - pad, hi: hi + pad, centre, replaced: segs.length - 1 };
  }, [samples]);

  const last = samples[samples.length - 1];
  const W = 1000;
  const H = 360;
  const M = { l: 14, r: 96, t: 14, b: 34 };

  if (!view || !last) {
    return (
      <div className="lv">
        <h2>The real market, live</h2>
        <p className="l-lead">{error ? `Could not reach a public Ethereum node (${error}). Retrying every few seconds.` : "Reading the real pool and the Chainlink feed from Ethereum mainnet…"}</p>
      </div>
    );
  }
  const t0 = samples[0].t;
  const t1 = Math.max(last.t, t0 + 1);
  const x = (t: number) => M.l + ((t - t0) / (t1 - t0)) * (W - M.l - M.r);
  const y = (v: number) => M.t + (1 - (v - view.lo) / (view.hi - view.lo)) * (H - M.t - M.b);
  const stepped = (key: "pool" | "feed") =>
    samples.map((s, i) => (i === 0 ? `${x(s.t).toFixed(1)},${y(s[key]).toFixed(1)}` : `${x(s.t).toFixed(1)},${y(samples[i - 1][key]).toFixed(1)} ${x(s.t).toFixed(1)},${y(s[key]).toFixed(1)}`)).join(" ");
  const gap = ((last.pool - last.feed) / last.feed) * 1e4;
  const staticLo = view.p0 * (1 - STATIC_HALF);
  const staticHi = view.p0 * (1 + STATIC_HALF);
  const staticIn = last.pool >= staticLo && last.pool <= staticHi;
  const cur = view.segs[view.segs.length - 1];
  const feedAge = Math.max(0, Math.round(now / 1000 - last.feedAt));
  const ago = Math.max(0, Math.round((now - last.t) / 1000));
  const minutes = Math.max(1, Math.round((t1 - t0) / 60000));
  const ticks = [0, 1, 2, 3].map((k) => view.lo + ((view.hi - view.lo) * k) / 3);

  return (
    <div className="lv">
      <h2>The real market, live</h2>
      <p className="l-lead">
        The real Uniswap v4 ETH/USDC pool and the Chainlink ETH/USD feed on Ethereum mainnet, read from a public node every few
        seconds. Canary isn't deployed on mainnet, so the two bands are a shadow: where a held band and a recentring band would sit
        as the real price moves.
      </p>
      <p className="lv-status" aria-live="polite">
        <span className={"lv-dot" + (error ? " off" : "")} aria-hidden="true" />
        {error ? "Reconnecting…" : "Live"} · block {last.block.toLocaleString("en-US")} · updated {ago}s ago · showing the last {minutes} minutes
      </p>
      <div className="lv-stats">
        <div>
          <p className="lv-num">{usd(last.pool)}</p>
          <p>pool price</p>
        </div>
        <div>
          <p className="lv-num">{usd(last.feed)}</p>
          <p>Chainlink feed, updated {feedAge}s ago</p>
        </div>
        <div>
          <p className="lv-num">{Math.abs(gap).toFixed(1)} bp</p>
          <p>{gap >= 0 ? "pool above" : "pool below"} the feed. The fence allows {FENCE_BP}</p>
        </div>
      </div>
      <div className="lv-gauge" role="img" aria-label={`Gap to the feed is ${Math.abs(gap).toFixed(1)} basis points of the ${FENCE_BP} the fence allows`}>
        <i style={{ width: `${Math.min(100, (Math.abs(gap) / FENCE_BP) * 100)}%` }} />
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" className="lv-svg" aria-label="The real pool price and the Chainlink feed over the last minutes, with a held band and a recentring band">
        {ticks.map((v) => (
          <g key={v}>
            <line x1={M.l} x2={W - M.r} y1={y(v)} y2={y(v)} className="rec-grid" />
            <text x={W - M.r + 8} y={y(v) + 4}>
              {usd(v)}
            </text>
          </g>
        ))}
        <rect x={M.l} width={W - M.l - M.r} y={y(staticHi)} height={Math.max(1, y(staticLo) - y(staticHi))} fill="#ffd21f" fillOpacity={0.16} stroke="#ffd21f" strokeOpacity={0.6} />
        {view.segs.map((g) => {
          const xa = x(samples[g.from].t);
          const xb = x(samples[g.to].t);
          return <rect key={g.from} x={xa} width={Math.max(2, xb - xa)} y={y(g.centre * (1 + RECENTRE_HALF))} height={y(g.centre * (1 - RECENTRE_HALF)) - y(g.centre * (1 + RECENTRE_HALF))} fill="#ff9f43" fillOpacity={0.28} stroke="#ff9f43" strokeOpacity={0.7} />;
        })}
        <polyline fill="none" stroke="#9fb5b4" strokeWidth={2} strokeDasharray="6 6" points={stepped("feed")} />
        <polyline fill="none" stroke="#eef3ef" strokeWidth={3} strokeLinejoin="round" points={stepped("pool")} />
        <circle cx={x(last.t)} cy={y(last.pool)} r={6} fill="#ffd21f" />
        <text x={M.l} y={H - 10}>
          {minutes} min ago
        </text>
        <text x={W - M.r} y={H - 10} textAnchor="end">
          now
        </text>
      </svg>
      <div className="lv-key">
        <span>
          <i style={{ background: "#eef3ef" }} />
          pool price
        </span>
        <span>
          <i className="dash" />
          Chainlink feed
        </span>
        <span>
          <i style={{ background: "#ffd21f" }} />
          held band, ±1% of the price when you opened this page
        </span>
        <span>
          <i style={{ background: "#ff9f43" }} />
          recentring band, ±0.5%, re-placed when the price drifts
        </span>
      </div>
      <div className="lv-stats lv-bands">
        <div>
          <p className="lv-num small">{staticIn ? "Inside" : "Outside"}</p>
          <p>
            the held band ({usd(staticLo)} to {usd(staticHi)}). {staticIn ? "It is earning fees." : "It holds one token and earns nothing."}
          </p>
        </div>
        <div>
          <p className="lv-num small">{view.replaced} {view.replaced === 1 ? "re-placement" : "re-placements"}</p>
          <p>by the recentring band since the first sample, now centred on {usd(cur.centre)}.</p>
        </div>
      </div>
      <p className="l-note">
        This is the real market, read live, with no wallet. It is a shadow, not Canary running: no strategy limits exist on mainnet. What a
        limit does when a strategy falls behind is shown on the real recorded days on the <a href="/#pool">home page</a>.
      </p>
    </div>
  );
}
