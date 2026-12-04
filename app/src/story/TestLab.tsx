// the test lab: every running strategy, the same market, one button. it plays the market for an hour (or three) with all of them
// acting, runs the check, and lists each strategy by its limit with what the last check did to it and why. nothing here is a
// separate simulation: it is the same market step and the same check the rest of the page uses, on the real contracts
import { useState } from "react";
import { hookAbi } from "../chain/abi";
import { client, send } from "../chain/core";
import type { Strategy } from "../chain/state";
import { PRESETS, why } from "../chain/words";
import { useApp } from "../live/app";
import { Banner, SandboxNote, share } from "../live/bits";
import { MARKETS, playMarket, type MarketKind } from "../live/market";
import { Select } from "../ui/Select";

const MARKET_HINT: Record<MarketKind, string> = {
  calm: "The price wanders in a narrow range. Strategies that sit in a band collect fees.",
  up: "tETH climbs steadily. A band that doesn't follow the price falls out of range.",
  down: "tETH slides steadily. The same test the other way.",
  jump: "Calm, then one sudden 4.5% drop. This is what the fence and the stress limit are for.",
};

// one line on what a strategy does
function does(s: Strategy) {
  if (s.kind === "general" && s.preset !== null) return PRESETS[s.preset]?.does ?? "Ranges set by its manager.";
  if (s.kind === "adaptive") return "Five price ranges that react to the market.";
  if (s.kind === "band") return "One narrow band around the price, opened once and never moved.";
  return "A strategy someone wrote.";
}

export function TestLab({ mine, start, onAdd }: { mine: Strategy[]; start: number; onAdd?: () => void }) {
  const { d, snap, history, refresh } = useApp();
  const [market, setMarket] = useState<MarketKind>("calm");
  const [hours, setHours] = useState(1);
  const [phase, setPhase] = useState("");
  const [error, setError] = useState("");
  const busy = !!phase;

  // one button: trade the hours with every strategy acting, then run the check so the limits move. the test chain signs for the runner
  const run = async () => {
    setError("");
    try {
      await playMarket(d, snap.live, market, true, hours * 12, (i) =>
        setPhase(`Trading${hours > 1 ? ` hour ${Math.floor(i / 12) + 1} of ${hours}` : ""}… ${((i % 12) + 1) * 5} of 60 min`),
      );
      setPhase("Running the check…");
      const hash = await send({ who: "depositor", address: d.depositor }, { address: d.hook, abi: hookAbi, functionName: "poke", args: [], gas: 12_000_000n });
      const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 100 });
      if (r.status !== "success") throw new Error("The check failed.");
      await refresh();
    } catch (e) {
      setError(why(e));
    }
    setPhase("");
  };

  const rows = mine
    .map((s) => ({ s, last: history.byId.get(s.id)?.checks.at(-1) ?? null }))
    .sort((a, b) => b.s.depth - a.s.depth || a.s.id - b.s.id);
  const top = Math.max(start * 2, ...rows.map((r) => r.s.depth * 1.1));
  const scored = rows.filter((r) => r.last && Math.abs(r.last.after - r.last.before) > 1e-9);
  const best = scored.length > 1 ? [...scored].sort((a, b) => b.last!.after / b.last!.before - a.last!.after / a.last!.before) : [];
  const lead = best.length ? best[0] : null;
  const trail = best.length ? best[best.length - 1] : null;
  const blocked = snap.mode !== 0 ? "Price protection is on, so strategies can't run now." : "";

  return (
    <>
      <header className="surface story-head lab-head">
        <h1>Test {mine.length} strategies against the same market.</h1>
        <p className="money-line">
          Pick a market and run it. Every strategy trades the same prices. Then a check scores each one against a plain full range
          position held through the same hour, and moves its limit.
        </p>
        <div className="actions lab-actions">
          <button className="primary next" onClick={run} disabled={busy || !!blocked}>
            {busy ? phase : `Run ${hours === 1 ? "an hour" : `${hours} hours`} and check`}
          </button>
          <label className="market-pick">
            Test market
            <Select
              value={market}
              onChange={(k) => setMarket(k as MarketKind)}
              disabled={busy}
              options={Object.entries(MARKETS).map(([k, m]) => ({ value: k, label: m.name }))}
            />
          </label>
          <span className="lab-hours" role="group" aria-label="How long">
            {[1, 3].map((h) => (
              <button key={h} aria-pressed={hours === h} onClick={() => setHours(h)} disabled={busy}>
                {h} {h === 1 ? "hour" : "hours"}
              </button>
            ))}
          </span>
          {onAdd && (
            <button onClick={onAdd} disabled={busy}>
              + Add another
            </button>
          )}
        </div>
        <p className="lab-hint">{MARKET_HINT[market]}</p>
        {blocked && <p className="bad">{blocked}</p>}
        {error && <p className="bad">{error}</p>}
        <SandboxNote />
        <Banner />
      </header>

      <main>
        <section className="band lab">
          <h2>Who is ahead</h2>
          <p className="muted">
            {lead && trail
              ? `Last test: ${lead.s.name} did best (limit ${share(lead.last!.before * start)} to ${share(lead.last!.after * start)}) and ${trail.s.name} did worst (${share(trail.last!.before * start)} to ${share(trail.last!.after * start)}).`
              : "Every strategy starts at the same limit. Run a test hour to see them separate."}
          </p>
          <ol className="lab-rows">
            {rows.map(({ s, last }, i) => {
              const moved = last ? last.after - last.before : 0;
              const flat = !last || Math.abs(moved) < 1e-9;
              return (
                <li key={s.id}>
                  <div className="lab-name">
                    <b>
                      {i + 1}. {s.name}
                    </b>
                    <small>{does(s)}</small>
                  </div>
                  <div className="lab-limit">
                    <div className="lab-track" role="img" aria-label={`Limit ${share(s.depth)} of the fund. Start is ${share(start)}.`}>
                      <i style={{ width: `${Math.min(100, (s.depth / top) * 100)}%` }} className={flat ? "" : moved > 0 ? "up" : "down"} />
                      <u style={{ left: `${(start / top) * 100}%` }} title={`start ${share(start)}`} />
                    </div>
                    <span>
                      <b>{share(s.depth)}</b> of the fund
                    </span>
                  </div>
                  <div className={"lab-change " + (flat ? "" : moved > 0 ? "up" : "down")}>
                    {!last ? (
                      <>No score yet</>
                    ) : flat ? (
                      <>Limit unchanged</>
                    ) : (
                      <>
                        {moved > 0 ? "▲" : "▼"} {share(last.before * start)} → {share(last.after * start)}
                      </>
                    )}
                  </div>
                  <div className="lab-why">
                    {!last
                      ? "Record started. Run a test hour to score it."
                      : last.score > 0
                        ? "Made money and beat the reserve, so its limit grew."
                        : last.score < 0
                          ? "Lost money or fell behind the reserve, so its limit shrank."
                          : "Matched the reserve. Matching it earns nothing."}{" "}
                    <a href={`/strategy/${s.id}`}>Details</a>
                  </div>
                </li>
              );
            })}
          </ol>
          <p className="muted lab-note">
            The limit is the most of the fund a strategy may hold. It starts at {share(start)} and can reach 50 times that. The market is
            made up and the money is fake, so a good result here proves the rule works, not that a strategy makes money.
          </p>
        </section>
      </main>
    </>
  );
}
