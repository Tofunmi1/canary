// the whole idea on one screen: a strategy starts small, it trades, a check moves its limit, and you can see why.
// the one button is always the next thing to do, worked out from the chain
import { useEffect, useState } from "react";
import { parseEventLogs } from "viem";
import { adaptiveAbi, bandAbi, genericAbi, hookAbi, tokenAbi } from "../chain/abi";
import { client } from "../chain/core";
import type { Check, Past } from "../chain/history";
import { num, same } from "../chain/math";
import { adaptiveDefaults, bandDefaults, presetConfig, type Strategy } from "../chain/state";
import { ADAPTIVE, PRESETS, why } from "../chain/words";
import { clock, money, score } from "../format";
import { useApp } from "../live/app";
import { ago, Banner, SandboxNote, share } from "../live/bits";
import { MARKETS, playMarket, type MarketKind } from "../live/market";
import { TxPanel, type Plan, type TxStep } from "../live/TxPanel";
import { Chart } from "../pages/Chart";
import { Proof } from "./Proof";
import { TestLab } from "./TestLab";
import { Select } from "../ui/Select";

// every strategy the contracts can run: Adaptive, a held band, and the ten presets of the general strategy
type Pick = { key: string; name: string; does: string; kind: "adaptive" | "band" | "general"; preset?: number };
const PICKS: Pick[] = [
  { key: "adaptive", name: ADAPTIVE.name, does: "Five price ranges that react to the market.", kind: "adaptive" },
  ...PRESETS.map((p, i): Pick => ({ key: `preset-${i}`, name: p.name, does: p.does, kind: "general", preset: i })),
  { key: "band", name: "Held band", does: "One narrow band around the price, opened once and never moved. Built for a pegged pair.", kind: "band" },
];

const flat = (c: Check, start: number) => share(c.before * start) === share(c.after * start);

export function Story() {
  const { d, snap, history, account, refresh } = useApp();
  const [plan, setPlan] = useState<Plan | null>(null);
  const [pick, setPick] = useState<string>("adaptive");
  const [market, setMarket] = useState<MarketKind>("calm");
  const [chosen, setChosen] = useState<number | null>(null);
  const [adding, setAdding] = useState(false);
  const [moving, setMoving] = useState("");
  const [error, setError] = useState("");
  const start = num(BigInt(d.w0));

  // the story is about the two real strategies. the proof's bad manager stays in its own box below
  const mine = snap.live.filter((s) => s.kind !== "other");
  const s: Strategy | undefined = mine.find((q) => q.id === chosen) ?? mine.at(-1);
  const past: Past | undefined = s ? history.byId.get(s.id) : undefined;
  const last = past?.checks.at(-1) ?? null;
  const hook = { address: d.hook, abi: hookAbi } as const;
  const showAdd = !s || adding;

  useEffect(() => setError(""), [snap.block]);

  const add = async () => {
    const me = account.address!;
    const minBond = BigInt(d.minBond);
    const allowed = await client.readContract({ address: d.token1, abi: tokenAbi, functionName: "allowance", args: [me, d.hook] });
    const amount = (((snap.navWei * BigInt(d.w0)) / 10n ** 18n) * 995n) / 1000n;
    const chosenPick = PICKS.find((p) => p.key === pick)!;
    const name = chosenPick.name;
    const code = chosenPick.kind === "adaptive" ? d.adaptive : chosenPick.kind === "band" ? d.band : d.generic;
    let id = 0;
    const steps: TxStep[] = [
      ...(allowed >= minBond
        ? []
        : [{ label: "Approve the safety deposit", call: () => ({ address: d.token1, abi: tokenAbi, functionName: "approve", args: [d.hook, minBond] }) }]),
      {
        label: "Open it",
        call: () => ({ ...hook, functionName: "openSleeve", args: [0, code, amount, minBond] }),
        after: (r) => (id = Number(parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "SleeveOpened" })[0].args.id)),
      },
      {
        label: "Set it up",
        call: () =>
          chosenPick.kind === "adaptive"
            ? { address: d.adaptive, abi: adaptiveAbi, functionName: "configure", args: [id, adaptiveDefaults(d)] }
            : chosenPick.kind === "band"
              ? { address: d.band, abi: bandAbi, functionName: "configure", args: [id, bandDefaults(d)] }
              : { address: d.generic, abi: genericAbi, functionName: "configure", args: [id, presetConfig(d, chosenPick.preset!)] },
      },
      { label: "Place its money", call: () => ({ ...hook, functionName: "run", args: [id, "0x"] }) },
      ...(snap.pokeDue || snap.lastPoke === 0
        ? [{ label: "Start its record", call: () => ({ ...hook, functionName: "poke", args: [] }) }]
        : []),
    ];
    setPlan({
      title: `Add ${name}`,
      review: [
        `It gets ${money(num(amount))} of the fund's money, ${share(start)} to start with.`,
        `You post a ${money(num(minBond))} safety deposit. If it loses, what it owes comes out of that first.`,
        `${steps.length} transactions, one after another.`,
      ],
      go: `Add ${name}`,
      steps,
      done: () => [`${name} is in. Next, let the market trade, then check it.`],
      then: () => {
        setAdding(false);
        setChosen(id);
      },
    });
  };

  const trade = async () => {
    setError("");
    try {
      await playMarket(d, snap.live, market, true, 12, (i) => setMoving(`Trading… ${(i + 1) * 5} of 60 min`));
      await refresh();
    } catch (e) {
      setError(why(e));
    }
    setMoving("");
  };

  const check = () =>
    setPlan({
      title: "Check the strategies",
      review: [
        "The check scores each strategy that has been running since the last one, and moves its limit.",
        "A strategy that is only starting gets its record started. Its first score comes next time.",
      ],
      steps: [{ label: "Run the check", call: () => ({ ...hook, functionName: "poke", args: [] }) }],
      done: () => ["Checked. Close this and the limit behind it has updated."],
    });

  // ---------------------------------------------------------------- what to say, and the next thing to do
  const unfinished = !!s && (s.step === "setup" || s.step === "place");
  const stage = showAdd ? 0 : snap.pokeDue ? 2 : last ? 3 : 1;
  const headline = showAdd
    ? "Give a new strategy a small part of the fund."
    : s!.W === 0
      ? `${s!.name} lost its whole limit. It can't be given money again.`
      : last
        ? flat(last, start)
          ? `The check left ${s!.name}'s limit at ${share(s!.depth)} of the fund.`
          : `The check ${last.after > last.before ? "raised" : "cut"} ${s!.name}'s limit from ${share(last.before * start)} to ${share(last.after * start)}.`
        : `${s!.name} may use ${share(s!.depth)} of the fund.`;
  const under = showAdd
    ? `The fund is ${money(snap.nav)}. A new strategy may use ${share(start)} of it. How it does decides whether that grows or shrinks.`
    : unfinished
      ? "It isn't finished being set up."
      : snap.pokeDue
        ? "It has traded since the last check. Check it to see what happens to its limit."
        : last
          ? "Let the market trade some more, then check again."
          : s!.step === "start"
            ? "Its record hasn't started. Let the market trade, then check."
            : "Its record has started. Let the market trade, then check: that gives its first score.";

  const blocked = !account.address
    ? "Choose an account, top right."
    : snap.mode !== 0
      ? ""
      : mine.length >= 5 || snap.live.length >= 5
        ? "All five slots are full."
        : num(snap.myCash) < num(BigInt(d.minBond))
          ? "This account needs test tUSDC for the safety deposit. Get some in the house."
          : "";

  const room = s ? s.mayHold - s.holds : 0;
  const limit = num(BigInt(d.runLossPerDay));

  // with two or more strategies running, the page is a test of all of them at once. one running (or adding one) is the guided walk
  const multi = mine.length >= 2 && !adding;

  return (
    <>
      {multi && <TestLab mine={mine} start={start} onAdd={snap.live.length < 5 ? () => setAdding(true) : undefined} />}
      <header className="surface story-head" hidden={multi}>
        <ol className="steps" aria-label="Where you are">
          {["Add a strategy", "It trades", "Check it", "See why"].map((name, i) => (
            <li key={name} className={i < stage ? "ok" : i === stage ? "now" : ""} aria-current={i === stage ? "step" : undefined}>
              {name}
            </li>
          ))}
        </ol>
        <h1>{headline}</h1>
        <p className="money-line">{under}</p>

        {showAdd ? (
          <>
            <div className="picks" role="radiogroup" aria-label="Which strategy">
              {PICKS.map((p) => (
                <label key={p.key} className={pick === p.key ? "on" : ""}>
                  <input type="radio" name="pick" checked={pick === p.key} onChange={() => setPick(p.key)} />
                  <b>{p.name}</b>
                  <span>{p.does}</span>
                </label>
              ))}
            </div>
            <div className="actions">
              <button className="primary next" onClick={add} disabled={!!blocked || snap.mode !== 0}>
                Add {PICKS.find((p) => p.key === pick)!.name}
              </button>
              {s && <button onClick={() => setAdding(false)}>Cancel</button>}
              {blocked && <span>{blocked}</span>}
            </div>
          </>
        ) : (
          <div className="actions">
            {unfinished ? (
              <a className="button primary next" href={`/manage/new/${s!.id}`}>
                Finish setting it up
              </a>
            ) : snap.pokeDue && snap.mode !== 2 ? (
              <button className="primary next" onClick={check} disabled={!account.address || !!moving}>
                Check it
              </button>
            ) : (
              <button className="primary next" onClick={trade} disabled={!!moving}>
                {moving || "Let it trade for an hour"}
              </button>
            )}
            {!unfinished && (
              <label className="market-pick">
                Test market
                <Select
                  value={market}
                  onChange={(k) => setMarket(k as MarketKind)}
                  disabled={!!moving}
                  options={Object.entries(MARKETS).map(([k, m]) => ({ value: k, label: m.name }))}
                />
              </label>
            )}
            {!unfinished && snap.pokeDue && (
              <button onClick={trade} disabled={!!moving}>
                {moving || "Trade another hour first"}
              </button>
            )}
          </div>
        )}
        {error && <p className="bad">{error}</p>}
        <SandboxNote />
        <Banner />
      </header>

      <main>
        {s && past && (
          <>
            {multi && <h2 className="lab-closer">Look closer at one strategy</h2>}
            {(mine.length > 1 || snap.live.length < 5) && (
              <nav className="story-tabs" aria-label="Strategies">
                {mine.map((q) => (
                  <button key={q.id} aria-pressed={q.id === s.id && !adding} onClick={() => (setChosen(q.id), setAdding(false))}>
                    {q.id}. {q.name}
                  </button>
                ))}
                {snap.live.length < 5 && (
                  <button aria-pressed={adding} onClick={() => setAdding(true)}>
                    + Add another
                  </button>
                )}
              </nav>
            )}

            <section className="story-grid">
              <Gauge s={s} past={past} start={start} />
              <div className="story-did">
                <h2>What it did</h2>
                <Chart past={past} prices={history.prices} now={{ time: snap.time, price: snap.price }} start={start} />
                <ol className="story-feed">
                  {past.items.slice(0, 4).map((i) => (
                    <li key={i.key}>
                      <time>{clock(i.time)}</time>
                      <span>{i.title}</span>
                      <small>{ago(snap.time - i.time)}</small>
                    </li>
                  ))}
                </ol>
                <p>
                  <a href={`/strategy/${s.id}`}>Full history and details</a>
                </p>
              </div>
            </section>

            <section className="band">
              <h2>Why its limit is what it is</h2>
              {!last ? (
                <p>No score yet. It starts at the fund's starting share, {share(start)}.</p>
              ) : (
                <div className="why">
                  <p className="why-lead">
                    {last.score > 0
                      ? "It made money and did better than the all-price reserve, with ETH's price moves mostly taken out."
                      : last.score < 0
                        ? "It lost money, or did worse than the all-price reserve, with ETH's price moves mostly taken out."
                        : "It didn't both make money and beat the reserve, so nothing was added or taken."}
                  </p>
                  <dl className="rows">
                    <dt>Score for the period</dt>
                    <dd>{score(last.score)}</dd>
                    <dt>{last.score < 0 ? "How hard a bad score counts" : "How much of the score counts"}</dt>
                    <dd>
                      {last.score < 0
                        ? "By the most it had in the pool, and trading losses in full"
                        : `${Math.round(last.atWork * 100)}%, the part of its limit that was in the pool when the period began`}
                    </dd>
                    <dt>Lost during its own runs</dt>
                    <dd>{money(last.runLost, 2)}</dd>
                    <dt>Checked</dt>
                    <dd>{clock(last.time)} UTC</dd>
                  </dl>
                </div>
              )}
              {room > s.mayHold * 0.05 && s.W > 0 && (
                <p className="muted">
                  A higher limit doesn't move money by itself. It holds {money(s.holds)} of the {money(s.mayHold)} it may
                  hold.{" "}
                  {same(s.curator, account.address) && <a href={`/strategy/${s.id}`}>Its manager can add money.</a>}
                </p>
              )}
            </section>
          </>
        )}

        <Proof />
        <DailyLimit limit={limit} />

        <section className="band">
          <h2>What this doesn't show</h2>
          <p>
            A good score isn't proof of skill or profit. The market here is made up, and the money is worthless. The score was tested on one pool, with made-up edges.
          </p>
        </section>
      </main>
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}

// how deep it is allowed to go, with where it has been
function Gauge({ s, past, start }: { s: Strategy; past: Past; start: number }) {
  const trail = [1, ...past.checks.map((c) => c.after)].map((w) => w * start);
  const floor = Math.max(start * 2, ...trail.map((t) => t * 1.15));
  // the box that holds the strategy's name is about 52px tall and hangs below its line, so the scale leaves that much room at the bottom
  const y = (x: number) => `calc((100% - 52px) * ${Math.min(1, x / floor)})`;
  return (
    <div className="gauge">
      <h2>How much it may use</h2>
      <p className="gauge-now">
        <b>{share(s.depth)}</b> of the fund, {money(s.mayHold)}
      </p>
      <div className="dwell" role="img" aria-label={`Allowed ${share(s.depth)} of the fund. The starting share is ${share(start)}.`}>
        <div className="dwell-start" style={{ top: y(start) }}>
          <span>start {share(start)}</span>
        </div>
        <i className="dwell-cable" style={{ height: y(s.depth) }} />
        {trail.slice(-12, -1).map((t, i) => (
          <i key={i} className="dwell-was" style={{ top: y(t), left: `${12 + i * 7}%` }} title={share(t)} />
        ))}
        <div className="dwell-cage" style={{ top: y(s.depth) }}>
          {s.name}
        </div>
      </div>
      <p className="muted">Deeper means more allowed. Dots are earlier limits.</p>
      <dl className="rows">
        <dt>Holds</dt>
        <dd>{money(s.holds)}</dd>
        <dt>In the pool</dt>
        <dd>{money(s.inPool)}</dd>
      </dl>
    </div>
  );
}

// how much of the fund's daily room for trading losses is gone
function DailyLimit({ limit }: { limit: number }) {
  const { d, snap } = useApp();
  const [used, setUsed] = useState(0);
  useEffect(() => {
    client.readContract({ address: d.hook, abi: hookAbi, functionName: "runSpend", args: [0] }).then(([spent, at]) => {
      const left = num(spent) - (limit * Math.max(0, snap.time - Number(at))) / 86400;
      setUsed(Math.max(0, left));
    });
  }, [snap.block]);
  const part = limit > 0 ? Math.min(1, used / limit) : 0;
  return (
    <section className="band">
      <h2>The fund's daily limit on trading losses</h2>
      <div className="split" role="img" aria-label={`${Math.round(part * 100)}% used`}>
        {part > 0 && <i style={{ width: `${part * 100}%` }} />}
      </div>
      <p>
        <b>{Math.round(part * 100)}% used.</b> Strategies together may lose about {money(limit * snap.nav)} a day to
        their own runs ({(limit * 100).toFixed(3)}% of the fund). It refills with time. Opening a new strategy doesn't
        reset it.
      </p>
    </section>
  );
}
