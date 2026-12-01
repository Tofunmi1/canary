// send a strategy in: choose, open, set up, place, start the record. everything after "choose" lives on chain, so
// leaving is safe and /manage/new/<id> picks up wherever that strategy has got to
import { useState } from "react";
import { parseEventLogs } from "viem";
import { adaptiveAbi, bandAbi, genericAbi, hookAbi, tokenAbi } from "../chain/abi";
import { client } from "../chain/core";
import { num, same } from "../chain/math";
import { adaptiveDefaults, bandDefaults, presetConfig, readStrategy, type Strategy } from "../chain/state";
import { ADAPTIVE, BAND, PRESETS } from "../chain/words";
import { money } from "../format";
import { useApp } from "../live/app";
import { TxPanel, type Plan } from "../live/TxPanel";
import { Banner, share } from "../live/bits";
import { go } from "../router";
import { wei } from "./Strategy";

const STEPS = ["Choose", "Open", "Set up", "Place", "Start record"];

type Choice = { kind: "adaptive" } | { kind: "general"; preset: number } | { kind: "band" };

const key = (hook: string, id: number) => `canary.choice.${hook}.${id}`;
const remember = (hook: string, id: number, c: Choice) => {
  try {
    localStorage.setItem(key(hook, id), JSON.stringify(c));
  } catch {}
};
const recall = (hook: string, id: number): Choice | null => {
  try {
    return JSON.parse(localStorage.getItem(key(hook, id)) ?? "null");
  } catch {
    return null;
  }
};

export function NewStrategy({ id }: { id: number | null }) {
  const { d, snap, account } = useApp();
  const [chosen, setChosen] = useState<Choice>({ kind: "adaptive" });
  const [opening, setOpening] = useState(false);
  const [plan, setPlan] = useState<Plan | null>(null);
  const start = num(BigInt(d.w0));
  const cap = start * snap.nav;
  const s = id === null ? null : (snap.live.find((q) => q.id === id) ?? null);
  const at = s
    ? { setup: 2, place: 3, start: 4, running: 5, closed: 5 }[s.step]
    : opening
      ? 1
      : 0;
  const name = s
    ? s.name
    : chosen.kind === "adaptive"
      ? ADAPTIVE.name
      : chosen.kind === "band"
        ? BAND.name
        : PRESETS[chosen.preset].name;

  const minBond = num(BigInt(d.minBond));
  // the pool's own books decide whether a strategy may open here. read from the hook, not from a report
  const m = snap.margin;
  const s2 = Number(m.s2) / 1e18;
  const cap2 = Number(m.max) / 1e18;
  const show = (x: number) => (x >= 0.01 ? x.toFixed(2) : x.toPrecision(2));
  const refused = m.max !== 0n && m.bars >= 4 && m.s2 > m.max;
  const waiting = m.max !== 0n && m.bars < 4;
  // one bar is d.marginBar seconds of pool history. the window slides, so a refusal can only be re-read, not scheduled
  const barLen = (n: number) => {
    const secs = n * d.marginBar;
    return secs >= 3600 ? `${(secs / 3600).toFixed(secs % 3600 ? 1 : 0)} h` : `${Math.max(1, Math.round(secs / 60))} min`;
  };
  const marginLine = !m.max
    ? "Admission is off on this chain."
    : waiting
      ? `The hook has ${m.bars} of 4 bars of this pool's history. It won't admit a strategy until it can measure the pool. Try again in about ${barLen(4 - m.bars)} of trading.`
      : refused
        ? `Pool margin s² = ${show(s2)}, above the ${show(cap2)} stop: the pool's own fees do not cover its price risk at any width, so no strategy may open here. The hook re-reads every ${barLen(1)}; check back after the next bar.`
        : `Pool margin s² = ${show(s2)}, under the ${show(cap2)} stop: the pool's own fees cover its price risk, so a strategy may open here.`;
  const blocked =
    id !== null
      ? ""
      : !account.address
        ? "Choose an account first."
        : snap.mode !== 0
          ? "Price protection is on. Strategies can't be opened right now."
          : refused
            ? marginLine
            : waiting
              ? marginLine
              : snap.live.length >= 5
                ? "All five slots are full. One has to close first."
                : num(snap.myCash) < minBond
                  ? `This account needs at least ${money(minBond)} test tUSDC for the safety deposit. On this local chain you can get some at /house.`
                  : "";

  return (
    <>
      <header className="surface">
        <a className="back" href="/manage">
          ‹ Manage
        </a>
        <h1>Send a strategy in. In this fund it may start with {share(start)}.</h1>
        <p className={refused || waiting ? "bad" : "muted"}>{marginLine}</p>
        <ol className="steps">
          {STEPS.map((n, i) => (
            <li key={n} aria-current={i === at ? "step" : undefined} className={i < at ? "ok" : i === at ? "now" : ""}>
              {n}
              {i < at && <span className="sr"> done</span>}
            </li>
          ))}
        </ol>
        <Banner />
      </header>

      <main className="flow">
        <section>
          {id !== null && !s ? (
            <p>
              Strategy {id} isn't open. <a href={`/strategy/${id}`}>See its history</a>
            </p>
          ) : s && !same(s.curator, account.address) ? (
            <p>
              Only the manager of strategy {s.id} can continue setting it up. Switch account, or{" "}
              <a href={`/strategy/${s.id}`}>look at it</a>.
            </p>
          ) : blocked ? (
            <p className="bad">{blocked}</p>
          ) : at === 0 ? (
            <Choose chosen={chosen} setChosen={setChosen} next={() => setOpening(true)} />
          ) : at === 1 ? (
            <Open chosen={chosen} cap={cap} back={() => setOpening(false)} open={setPlan} />
          ) : (
            <Rest s={s!} at={at} open={setPlan} />
          )}
        </section>

        <aside className="preview" aria-label="The slot as it will look">
          <div className="pod">
            <b>{s ? share(s.depth) : share(start)}</b>
            <strong>{name}</strong>
            <small>
              {at === 0 && "not opened"}
              {at === 1 && "not opened"}
              {at === 2 && "open, needs setting up"}
              {at === 3 && "set up, nothing in the pool"}
              {at === 4 && "placed, waiting for first check"}
              {at === 5 && "being scored"}
            </small>
            {s && (
              <small>
                holds {money(s.holds)}, {money(s.inPool)} in the pool
              </small>
            )}
          </div>
        </aside>
      </main>
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}

function Choose({ chosen, setChosen, next }: { chosen: Choice; setChosen: (c: Choice) => void; next: () => void }) {
  const preset = chosen.kind === "general" ? chosen.preset : 1;
  return (
    <>
      <h2>Choose a strategy</h2>
      <fieldset className="choices">
        <legend className="sr">Kind of strategy</legend>
        <label className={chosen.kind === "adaptive" ? "on" : ""}>
          <input type="radio" name="kind" checked={chosen.kind === "adaptive"} onChange={() => setChosen({ kind: "adaptive" })} />
          <span>
            <b>{ADAPTIVE.name}</b>
            {ADAPTIVE.does}
          </span>
        </label>
        <label className={chosen.kind === "general" ? "on" : ""}>
          <input
            type="radio"
            name="kind"
            checked={chosen.kind === "general"}
            onChange={() => setChosen({ kind: "general", preset })}
          />
          <span>
            <b>General-purpose</b>
            One contract with ten ready-made ways of placing ranges.
          </span>
        </label>
        <label className={chosen.kind === "band" ? "on" : ""}>
          <input type="radio" name="kind" checked={chosen.kind === "band"} onChange={() => setChosen({ kind: "band" })} />
          <span>
            <b>{BAND.name}</b>
            {BAND.does}
          </span>
        </label>
      </fieldset>
      {chosen.kind === "general" && (
        <div className="preset">
          <label>
            Preset
            <select value={preset} onChange={(e) => setChosen({ kind: "general", preset: Number(e.target.value) })}>
              {PRESETS.map((p, i) => (
                <option key={p.name} value={i}>
                  {p.name}
                  {p.swaps ? "" : " (no swaps)"}
                </option>
              ))}
            </select>
          </label>
          <p>{PRESETS[preset].does}</p>
          <p className="muted">
            {PRESETS[preset].swaps ? "It can swap the fund's money." : "It doesn't swap."}
          </p>
        </div>
      )}
      <p className="muted">
        These are starting points. Only the held band has a positive replay anywhere in our work, on a pegged pair,
        and it is a small edge with a depeg tail. On a volatile pair it is not expected to pay, and the pool's own
        margin reading decides that before the strategy is opened.
      </p>
      <button className="primary dark" onClick={next}>
        Continue to Open
      </button>
    </>
  );
}

function Open({ chosen, cap, back, open }: { chosen: Choice; cap: number; back: () => void; open: (p: Plan) => void }) {
  const { d, snap, account } = useApp();
  const minBond = num(BigInt(d.minBond));
  const most = Math.floor(cap * 0.995);
  const [amount, setAmount] = useState(String(most));
  const [bond, setBond] = useState(String(minBond));
  const name =
    chosen.kind === "adaptive" ? ADAPTIVE.name : chosen.kind === "band" ? BAND.name : PRESETS[chosen.preset].name;

  const review = async () => {
    const need = wei(Number(bond));
    const allowed = await client.readContract({
      address: d.token1,
      abi: tokenAbi,
      functionName: "allowance",
      args: [account.address!, d.hook],
    });
    let made = 0;
    open({
      title: `Open ${name}`,
      review: [
        `${money(Number(amount))} of the fund's money goes to this strategy. It is not your money.`,
        `${money(Number(bond))} moves from your wallet as a safety deposit. It pays back fees owed, an unrecovered drawdown, and how far this strategy finishes behind simply holding the pool. Past that amount the loss is forgiven and the depositors carry it.`,
        `Manager fee: ${Math.round(num(BigInt(d.feePhi)) * 100)}% of new gains beyond what the reserve made, paid as fund shares after ${Math.round(d.vestSecs / 86400)} days. It can be taken back after losses.`,
        "Who can ask it to act: anyone. Its own rules decide whether anything happens.",
      ],
      steps: [
        ...(allowed >= need
          ? []
          : [
              {
                label: "Approve tUSDC",
                call: () => ({ address: d.token1, abi: tokenAbi, functionName: "approve", args: [d.hook, need] }),
              },
            ]),
        {
          label: "Open strategy",
          call: () => ({
            address: d.hook,
            abi: hookAbi,
            functionName: "openSleeve",
            args: [0, chosen.kind === "adaptive" ? d.adaptive : chosen.kind === "band" ? d.band : d.generic, wei(Number(amount)), need],
          }),
        },
      ],
      done: (r) => {
        made = Number(parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "SleeveOpened" })[0].args.id);
        remember(d.hook, made, chosen);
        return [`Strategy ${made} is open. Next, set it up.`];
      },
      then: () => go(`/manage/new/${made}`),
    });
  };

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        review();
      }}
    >
      <h2>Open {name}</h2>
      <label>
        Money from the fund ($)
        <input type="number" min="1" max={Math.floor(cap)} step="any" required value={amount} onChange={(e) => setAmount(e.target.value)} />
        <small>Up to {money(cap)}. This is the fund's money, not yours.</small>
      </label>
      <label>
        Your safety deposit ($)
        <input type="number" min={minBond} step="any" required value={bond} onChange={(e) => setBond(e.target.value)} />
        <small>
          At least {money(minBond)}. You have {money(num(snap.myCash))}.
        </small>
      </label>
      <div className="row">
        <button className="primary dark">Review and open</button>
        <button type="button" onClick={back}>
          Back
        </button>
      </div>
    </form>
  );
}

function Rest({ s, at, open }: { s: Strategy; at: number; open: (p: Plan) => void }) {
  const { d, snap } = useApp();
  const kept = recall(d.hook, s.id);
  const [preset, setPreset] = useState(kept?.kind === "general" ? kept.preset : 1);
  const hook = { address: d.hook, abi: hookAbi } as const;
  const one = (title: string, review: string[], label: string, call: Plan["steps"][number]["call"], done: Plan["done"]) =>
    open({ title, review, steps: [{ label, call }], done });

  if (at === 2) {
    if (s.kind === "other") return <p>This app doesn't know how to set up this contract.</p>;
    const adaptive = s.kind === "adaptive";
    const band = s.kind === "band";
    if (band)
      return (
        <>
          <h2>Set it up</h2>
          <p>
            One band, ±{d.spacing * 10} ticks ({(d.spacing * 10 * 0.01).toFixed(2)}%) around the price at the open,
            pulled out if the pool moves {d.spacing * 30} ticks ({(d.spacing * 30 * 0.01).toFixed(2)}%) away from the
            feed, and stopped for good if the feed itself moves {d.spacing * 50} ticks (
            {(d.spacing * 50 * 0.01).toFixed(2)}%).
          </p>
          <p className="muted">
            It opens once at the feed's price and then does nothing. Only you can restart it after a stop.
          </p>
          <p className="muted">
            This local pool is a volatile pair, not the pegged pair where the band was measured. Expect it to sit out
            here; the mechanics are what this shows.
          </p>
          <button
            className="primary dark"
            onClick={() =>
              one(
                "Save settings",
                ["Saves the held-band settings. No money moves.", "The band opens at the feed's price on the next run."],
                "Save settings",
                () => ({ address: d.band, abi: bandAbi, functionName: "configure", args: [s.id, bandDefaults(d)] }),
                () => ["Saved. Next, have it place its band."],
              )
            }
          >
            Save settings
          </button>
        </>
      );
    return (
      <>
        <h2>Set it up</h2>
        {adaptive ? (
          <p>The suggested settings are used. They are first guesses, none has been tuned.</p>
        ) : (
          <div className="preset">
            <label>
              Preset
              <select value={preset} onChange={(e) => setPreset(Number(e.target.value))}>
                {PRESETS.map((p, i) => (
                  <option key={p.name} value={i}>
                    {p.name}
                    {p.swaps ? "" : " (no swaps)"}
                  </option>
                ))}
              </select>
            </label>
            <p>{PRESETS[preset].does}</p>
          </div>
        )}
        <button
          className="primary dark"
          onClick={() =>
            one(
              "Save settings",
              [adaptive ? "Saves the suggested Adaptive settings." : `Saves the ${PRESETS[preset].name} preset.`, "No money moves."],
              "Save settings",
              () =>
                adaptive
                  ? { address: d.adaptive, abi: adaptiveAbi, functionName: "configure", args: [s.id, adaptiveDefaults(d)] }
                  : { address: d.generic, abi: genericAbi, functionName: "configure", args: [s.id, presetConfig(d, preset)] },
              () => ["Saved. Next, have it place its positions."],
            )
          }
        >
          Save settings
        </button>
      </>
    );
  }

  if (at === 3)
    return (
      <>
        <h2>Place its positions</h2>
        <p>
          Do this before the record starts: a check weighs a score by how much was in the pool when the period began.
        </p>
        <button
          className="primary dark"
          onClick={() =>
            one(
              "Place positions",
              [
                "The strategy puts ranges in the pool, and may swap first, inside its limits.",
                "A preview of the ranges isn't available. The result is shown after.",
              ],
              "Place positions",
              () => ({ ...hook, functionName: "run", args: [s.id, "0x"] }),
              async () => {
                const n = await readStrategy(d, s.id, snap.nav, snap.price);
                return [`${n.ranges.length} ranges placed, ${money(n.inPool)} of ${money(n.holds)} in the pool.`];
              },
            )
          }
        >
          Place positions
        </button>
      </>
    );

  if (at === 4) {
    const wait = snap.lastPoke + d.cooldown - snap.time;
    return (
      <>
        <h2>Start its record</h2>
        <p>The first check starts the clock. The first score comes at the check after that.</p>
        {s.ranges.length === 0 && <p className="bad">It has nothing in the pool, so the next period would hardly count.</p>}
        {snap.pokeDue && snap.mode !== 2 ? (
          <button
            className="primary dark"
            onClick={() =>
              one(
                "Run the first check",
                ["It starts this strategy's clock, and scores any strategy that was already waiting to be scored."],
                "Run the check",
                () => ({ ...hook, functionName: "poke", args: [] }),
                () => ["Its record has started."],
              )
            }
          >
            Run the check
          </button>
        ) : (
          <p>
            No check is due yet.{" "}
            {wait > 0 ? `One can run in ${Math.ceil(wait / 60)} min of chain time.` : "It needs a new price from the feed."}{" "}
            Come back later. Nothing is lost.
          </p>
        )}
      </>
    );
  }

  return (
    <>
      <h2>It's in</h2>
      <p>Its record has started. Move the market, run another check, and see what happens to its limit.</p>
      <a className="button primary dark" href={`/strategy/${s.id}`}>
        See {s.name}
      </a>
    </>
  );
}
