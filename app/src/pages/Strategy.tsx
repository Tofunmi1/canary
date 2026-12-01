// one strategy: what it may hold and why, what it did, and (for its manager) what can be changed
import { useEffect, useRef, useState } from "react";
import { parseEventLogs, type TransactionReceipt } from "viem";
import { hookAbi, tokenAbi } from "../chain/abi";
import { client, simulate, type Call } from "../chain/core";
import { tickRange, type Group, type Past } from "../chain/history";
import { num, same, short } from "../chain/math";
import { presetConfig, readAdaptive, readStrategy, type AdaptiveNow, type Strategy as S } from "../chain/state";
import { ADAPTIVE, PRESETS, REGIMES } from "../chain/words";
import { genericAbi } from "../chain/abi";
import { clock, date, money } from "../format";
import { useApp } from "../live/app";
import { TxPanel, type Plan } from "../live/TxPanel";
import { Chart } from "./Chart";
import { ago, Banner, share } from "../live/bits";

export const wei = (x: number) => BigInt(Math.round(x * 1e6)) * 10n ** 12n;

const FILTERS: [Group | "all", string][] = [
  ["all", "All"],
  ["move", "Strategy moves"],
  ["check", "Checks"],
  ["manager", "Manager"],
  ["protection", "Protection"],
];

// a closed one is no longer in the live list, so it is read on its own
function useStrategy(id: number) {
  const { d, snap } = useApp();
  const live = snap.live.find((s) => s.id === id);
  const [gone, setGone] = useState<S | null>(null);
  // the page must not blink out while a just closed one is read again, an open panel would go with it
  const last = useRef<S | null>(null);
  if (live) last.current = live;
  useEffect(() => {
    if (!live) readStrategy(d, id, snap.nav, snap.price).then(setGone, () => {});
  }, [live, id, snap.block]);
  return live ?? (gone?.id === id ? gone : last.current);
}

export function StrategyPage({ id }: { id: number }) {
  const { history } = useApp();
  const s = useStrategy(id);
  const past = history.byId.get(id);
  if (!past)
    return (
      <div className="notice">
        <h1>There's no strategy {id}.</h1>
        <p>
          <a href="/strategies">Back to the strategies</a>
        </p>
      </div>
    );
  if (!s)
    return (
      <div className="notice">
        <p>Reading strategy {id}…</p>
      </div>
    );
  return <Detail s={s} past={past} />;
}

function Detail({ s, past }: { s: S; past: Past }) {
  const { d, snap, history, account } = useApp();
  const [plan, setPlan] = useState<Plan | null>(null);
  const [filter, setFilter] = useState<Group | "all">("all");
  const [adaptive, setAdaptive] = useState<AdaptiveNow | null>(null);
  const [can, setCan] = useState({ stop: false, deleverage: false, fees: 0 });
  const start = num(BigInt(d.w0));
  const mine = same(s.curator, account.address);
  const hook = { address: d.hook, abi: hookAbi } as const;

  useEffect(() => {
    if (s.kind === "adaptive" && s.step !== "setup") readAdaptive(d, s.id).then(setAdaptive, () => setAdaptive(null));
  }, [s.id, s.kind, s.step, snap.block]);

  // protective actions and fee collection are only offered when they would really do something
  useEffect(() => {
    let on = true;
    const who = account.address ? account : { who: "depositor" as const, address: d.depositor };
    const tryIt = (functionName: string) =>
      simulate(who, { ...hook, functionName, args: [s.id] }).then(
        (r) => r,
        () => null,
      );
    Promise.all([
      s.active ? tryIt("stop") : null,
      s.active ? tryIt("deleverage") : null,
      s.tranches ? tryIt("releaseVested") : null,
    ]).then(([a, b, c]) => on && setCan({ stop: !!a, deleverage: !!b, fees: c ? num(c.result as bigint) : 0 }));
    return () => {
      on = false;
    };
  }, [s.id, snap.block, account.address]);

  const last = history.lastCheck.get(s.id);
  const headline = !s.active
    ? "Closed. Its history stays here."
    : `It may hold ${share(s.depth)} of the fund.`;
  const reason = !s.active
    ? ""
    : s.W === 0
      ? "Its record is at zero, for good. It can't be given money again. Its manager can close it and start over."
      : s.step === "setup"
      ? "It's open but not set up yet."
      : s.step === "place"
        ? "It's set up. It has nothing in the pool yet."
        : s.step === "start"
          ? "Its record starts at the next check. The first score comes at the check after that."
          : !last
            ? "It hasn't been scored yet. This is the starting share."
            : share(last.after * start) === share(last.before * start)
              ? "The last check left that unchanged."
              : last.after > last.before
                ? "The last check raised it."
                : "The last check lowered it.";

  const act = () =>
    setPlan({
      title: `Ask ${s.name} to act`,
      review: [
        "Its own rules decide what happens: it may move ranges or swap the fund's money inside its limits.",
        "A preview of the new ranges isn't available. The result is shown after.",
      ],
      steps: [{ label: "Ask it to act", call: () => ({ ...hook, functionName: "run", args: [s.id, "0x"] }) }],
      done: async (r: TransactionReceipt) => {
        const log = parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "Session" })[0];
        const now = await readStrategy(d, s.id, snap.nav, snap.price);
        return [
          `It ran. ${now.ranges.length} ranges now, ${money(now.inPool)} in the pool.`,
          `Value before and after: ${money(num(log.args.valueBefore), 2)} to ${money(num(log.args.valueAfter), 2)}.`,
        ];
      },
    });

  const simple = (title: string, review: string[], label: string, call: () => Call, result: string) =>
    setPlan({ title, review, steps: [{ label, call }], done: () => [result] });

  const items = past.items.filter((i) => filter === "all" || i.group === filter);

  return (
    <>
      <header className="surface">
        <a className="back" href="/strategies">
          ‹ Strategies
        </a>
        <p className="who">
          <b>
            {s.id}. {s.name}
          </b>
          , managed by {mine ? "you" : short(s.curator)}
          {s.kind === "general" && ", a general-purpose preset or setting"}
        </p>
        <h1>{headline}</h1>
        {reason && <p className="money-line">{reason}</p>}
        <div className="actions">
          {s.step !== "closed" && s.step !== "running" && mine && (
            <a className="button primary" href={`/manage/new/${s.id}`}>
              Continue setting up
            </a>
          )}
          {s.active && s.step !== "setup" && (
            <button className={mine && s.step === "running" ? "primary" : ""} onClick={act}>
              Ask it to act
            </button>
          )}
          {can.stop && (
            <button
              onClick={() =>
                simple(
                  "Score it now",
                  ["Its loss this period is large enough to be scored early.", "It then waits for the next check."],
                  "Score it now",
                  () => ({ ...hook, functionName: "stop", args: [s.id] }),
                  "It was scored.",
                )
              }
            >
              Score it now
            </button>
          )}
          {can.deleverage && (
            <button
              onClick={() =>
                simple(
                  "Remove its positions",
                  ["Price protection is on, so anyone can take its ranges out of the pool.", "The money stays in the strategy."],
                  "Remove its positions",
                  () => ({ ...hook, functionName: "deleverage", args: [s.id] }),
                  "Its positions were removed.",
                )
              }
            >
              Remove its positions
            </button>
          )}
        </div>
        <Banner />
      </header>

      <main>
        {s.active && (
          <section className="band">
            <p className="figures">
              <span>
                May hold <b>{money(s.mayHold)}</b>
              </span>
              <span>
                Holds <b>{money(s.holds)}</b>
              </span>
              <span>
                In the pool <b>{money(s.inPool)}</b>
              </span>
            </p>
            <p className="muted">
              {s.crashCap === null ? (
                <>A second limit, for sudden price moves, can also cap what goes in the pool. It moves with the price,
                  so the app can't quote it while the feed is unusable.</>
              ) : s.crashCap < s.mayHold ? (
                <>A second limit, for sudden price moves, caps this at <b>{money(s.crashCap)}</b> right now, less than
                  the record alone would allow ({money(s.mayHold)}). It is measured against a 20% move either way, so a
                  tighter range gets less.</>
              ) : (
                <>A second limit, for sudden price moves, also applies. At this range it is not the binding one: the
                  record's {money(s.mayHold)} is.</>
              )}
            </p>
            {adaptive && (
              <p className="reading">
                Right now it reads the market as <b>{REGIMES[adaptive.regime].toLowerCase()}</b>. Typical hourly swing about{" "}
                {(adaptive.swing / 100).toFixed(1)}%, so its core range would be {(adaptive.half / 100).toFixed(1)}% each
                side.{" "}
                {adaptive.quoted &&
                  (Math.abs(adaptive.lean) < 0.01
                    ? "At its last quote its tokens were about balanced."
                    : `At its last quote it held too much ${adaptive.lean > 0 ? "tETH" : "tUSDC"}, ${Math.abs(adaptive.lean * 100).toFixed(0)}% of the way to all one token.`)}
              </p>
            )}
          </section>
        )}

        <section className="band">
          <h2>What it did</h2>
          <Chart past={past} prices={history.prices} now={{ time: snap.time, price: snap.price }} start={start} />
        </section>

        <section className="band">
          <h2>Timeline</h2>
          <div className="filters" role="group" aria-label="Show">
            {FILTERS.map(([k, name]) => (
              <button key={k} aria-pressed={filter === k} onClick={() => setFilter(k)}>
                {name}
              </button>
            ))}
          </div>
          {items.length === 0 && <p className="muted">Nothing of this kind yet.</p>}
          <ol className="timeline">
            {items.map((i) => (
              <li key={i.key} className={i.group}>
                <details>
                  <summary>
                    <time title={date(i.time)}>{clock(i.time)}</time>
                    <span>{i.title}</span>
                    <small>{ago(snap.time - i.time)}</small>
                  </summary>
                  {i.lines.map((l, n) => (
                    <p key={n}>{l}</p>
                  ))}
                  <p className="muted">Transaction {short(i.tx)}</p>
                </details>
              </li>
            ))}
          </ol>
          <p className="muted">
            Adding or returning money, deposit changes and code changes aren't listed: the contracts don't record them
            yet.
          </p>
        </section>

        <section className="band">
          <details>
            <summary>Setup and safety deposit</summary>
            <p>
              {s.kind === "adaptive"
                ? ADAPTIVE.does
                : s.preset !== null
                  ? PRESETS[s.preset].does
                  : s.kind === "general"
                    ? "Its settings don't match a preset."
                    : "A contract this app doesn't know. Its moves are listed, but not explained."}
            </p>
            {s.ranges.length > 0 && <p>Ranges now (tUSDC per tETH): {s.ranges.map(tickRange).join(", ")}.</p>}
            <p className="mono">Strategy contract {s.code}</p>
            <p>
              Safety deposit: {money(s.bond, 2)}. It pays back fees owed, an unrecovered drawdown, and how far this
              strategy finishes behind simply holding the pool. Past that amount the loss is forgiven and the
              depositors carry it.
            </p>
            {s.tranches > 0 && <p>It has manager fees set aside. Each waits {Math.round(d.vestSecs / 86400)} days and can shrink after a loss.</p>}
            {can.fees > 0 && (
              <button
                onClick={() =>
                  simple(
                    "Collect fees",
                    ["Fees that finished waiting go to the manager as fund shares."],
                    "Collect fees",
                    () => ({ ...hook, functionName: "releaseVested", args: [s.id] }),
                    "The fee is now fund shares on the manager's account.",
                  )
                }
              >
                Collect fees that are ready
              </button>
            )}
          </details>
        </section>

        {mine && s.active && <Manage s={s} open={setPlan} />}
        {mine && !s.active && s.bond > 0 && <Collect s={s} open={setPlan} />}
      </main>
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}

function Collect({ s, open }: { s: S; open: (p: Plan) => void }) {
  const { d, snap } = useApp();
  const left = s.bondUnlock - snap.time;
  return (
    <section className="band">
      <h2>Your safety deposit</h2>
      {left > 0 ? (
        <p>
          {money(s.bond, 2)}, ready in about {Math.ceil(left / 3600)} h of chain time.
        </p>
      ) : (
        <button
          className="primary"
          onClick={() =>
            open({
              title: "Collect your safety deposit",
              review: [`${money(s.bond, 2)} returns to your wallet.`],
              steps: [
                {
                  label: "Collect deposit",
                  call: () => ({ address: d.hook, abi: hookAbi, functionName: "withdrawBond", args: [s.id] }),
                },
              ],
              done: () => [`${money(s.bond, 2)} is back in your wallet.`],
            })
          }
        >
          Collect {money(s.bond, 2)}
        </button>
      )}
    </section>
  );
}

function Manage({ s, open }: { s: S; open: (p: Plan) => void }) {
  const { d, snap, account } = useApp();
  const room = Math.max(0, s.mayHold - s.holds);
  const [add, setAdd] = useState("");
  const [back, setBack] = useState("25");
  const [more, setMore] = useState("");
  const [preset, setPreset] = useState(s.preset ?? 1);
  const hook = { address: d.hook, abi: hookAbi } as const;
  const one = (title: string, review: string[], label: string, call: () => Call, result: () => Promise<string[]> | string[]) =>
    open({ title, review, steps: [{ label, call }], done: result });
  const after = async () => {
    const n = await readStrategy(d, s.id, snap.nav, snap.price);
    return [`It now holds ${money(n.holds)} of the ${money(n.mayHold)} it may hold.`];
  };

  const deposit = async () => {
    const amount = wei(Number(more));
    const allowed = await client.readContract({
      address: d.token1,
      abi: tokenAbi,
      functionName: "allowance",
      args: [account.address!, d.hook],
    });
    open({
      title: "Add to the safety deposit",
      review: [`${money(Number(more), 2)} moves from your wallet into the deposit.`],
      steps: [
        ...(allowed >= amount
          ? []
          : [{ label: "Approve tUSDC", call: () => ({ address: d.token1, abi: tokenAbi, functionName: "approve", args: [d.hook, amount] }) }]),
        { label: "Add to deposit", call: () => ({ ...hook, functionName: "postBond", args: [s.id, amount] }) },
      ],
      done: () => ["The deposit is bigger now."],
    });
  };

  return (
    <section className="band manage">
      <h2>Manage</h2>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          one(
            "Add money",
            [`${money(Number(add), 2)} moves from the fund's reserve into this strategy.`, "It can't go over what the record allows."],
            "Add money",
            () => ({ ...hook, functionName: "fund", args: [s.id, wei(Number(add))] }),
            after,
          );
        }}
      >
        <label>
          Add money from the fund ($)
          <input type="number" min="0.01" step="any" value={add} onChange={(e) => setAdd(e.target.value)} required />
        </label>
        <button>Add</button>
        <span className="muted">Room for about {money(room)}.</span>
      </form>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          one(
            "Return money",
            [`${back}% of what it holds outside its ranges goes back to the fund's reserve.`],
            "Return money",
            () => ({ ...hook, functionName: "release", args: [s.id, Number(back) * 100] }),
            after,
          );
        }}
      >
        <label>
          Return idle money to the fund (%)
          <input type="number" min="1" max="100" step="1" value={back} onChange={(e) => setBack(e.target.value)} required />
        </label>
        <button>Return</button>
      </form>
      {s.kind === "general" && s.step !== "setup" && (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            one(
              `Change to ${PRESETS[preset].name}`,
              [PRESETS[preset].does, "Its record stays, even though it was earned with the old settings."],
              "Save settings",
              () => ({ address: d.generic, abi: genericAbi, functionName: "configure", args: [s.id, presetConfig(d, preset)] }),
              () => ["Saved. The new settings apply the next time it acts."],
            );
          }}
        >
          <label>
            Change preset
            <select value={preset} onChange={(e) => setPreset(Number(e.target.value))}>
              {PRESETS.map((p, i) => (
                <option key={p.name} value={i}>
                  {p.name}
                </option>
              ))}
            </select>
          </label>
          <button disabled={preset === s.preset}>Change</button>
        </form>
      )}
      <form
        onSubmit={(e) => {
          e.preventDefault();
          deposit();
        }}
      >
        <label>
          Add to the safety deposit ($)
          <input type="number" min="0.01" step="any" value={more} onChange={(e) => setMore(e.target.value)} required />
        </label>
        <button>Add</button>
      </form>
      <div className="close-row">
        <button
          onClick={() =>
            one(
              `Close strategy ${s.id}`,
              [
                "If it can be scored, the unfinished period is scored first.",
                "Its positions come out of the pool and its money goes back to the fund.",
                "Manager fees still waiting keep their dates.",
                `Your safety deposit unlocks ${Math.round(d.bondNotice / 3600)} h later. Closing can't be undone.`,
              ],
              "Close strategy",
              () => ({ ...hook, functionName: "close", args: [s.id] }),
              () => ["Closed. Its slot is free. Collect your deposit from this page when it unlocks."],
            )
          }
        >
          Close strategy
        </button>
      </div>
    </section>
  );
}
