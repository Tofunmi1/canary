// the manager's page: your strategies, what's next for each, and what is still waiting for you
import { useEffect, useState } from "react";
import { hookAbi } from "../chain/abi";
import { num, same } from "../chain/math";
import { readStrategy, type Strategy } from "../chain/state";
import { money } from "../format";
import { useApp } from "../live/app";
import { TxPanel, type Plan } from "../live/TxPanel";
import { Banner, share } from "../live/bits";

const NEXT: Record<Strategy["step"], string> = {
  setup: "Next: set it up",
  place: "Next: place its positions",
  start: "Next: start its record",
  running: "Being scored",
  closed: "Closed",
};

export function Manage() {
  const { d, snap, history, account } = useApp();
  const [closed, setClosed] = useState<Strategy[]>([]);
  const [plan, setPlan] = useState<Plan | null>(null);
  const open = snap.live.filter((s) => same(s.curator, account.address));
  const mineClosed = [...history.byId.values()].filter((p) => p.closed !== null && same(p.curator, account.address));

  useEffect(() => {
    let on = true;
    Promise.all(mineClosed.map((p) => readStrategy(d, p.id, snap.nav, snap.price))).then((c) => on && setClosed(c));
    return () => {
      on = false;
    };
  }, [snap.block, account.address, mineClosed.length]);

  // a closed strategy still matters while a deposit or a fee is waiting on it
  const owed = closed.filter((s) => same(s.curator, account.address) && (s.bond > 0 || s.tranches > 0));
  const ready = owed.filter((s) => s.bond > 0 && snap.time >= s.bondUnlock).length;
  const full = snap.live.length >= 5;
  // only a strategy's own manager can close it. the contract checks that, so nobody can kick out somebody else's
  const closeIt = (s: Strategy) =>
    setPlan({
      title: `Close strategy ${s.id}, ${s.name}`,
      review: [
        "If it can be scored, the unfinished period is scored first.",
        "Its positions come out of the pool and its money goes back to the fund.",
        `Your safety deposit unlocks ${Math.round(d.bondNotice / 3600)} h later. Closing can't be undone.`,
      ],
      steps: [{ label: "Close strategy", call: () => ({ address: d.hook, abi: hookAbi, functionName: "close", args: [s.id] }) }],
      done: () => ["Closed. Its slot is free. Collect your deposit from the strategy's page when it unlocks."],
    });

  return (
    <>
      <header className="surface">
        <h1>
          {open.length === 0
            ? "You aren't running a strategy."
            : `You're running ${open.length === 1 ? "1 strategy" : `${open.length} strategies`}.`}
        </h1>
        <p className="money-line">
          A manager runs a strategy with a small part of the fund's money and posts a safety deposit of at least{" "}
          {money(num(BigInt(d.minBond)))}. In this fund it may start with {share(num(BigInt(d.w0)))}. It places real v4 ranges and swaps in the pool but never holds the
          money, and you earn a fee share that vests over 21 days.
          {ready > 0 && ` ${ready === 1 ? "A deposit is" : `${ready} deposits are`} ready to collect.`}
        </p>
        <div className="actions">
          {!full && snap.mode === 0 && (
            <a className="button primary" href="/manage/new">
              Send a strategy in
            </a>
          )}
          {full && <span>All five slots are full.</span>}
        </div>
        <Banner />
      </header>
      <main>
        {open.length > 0 && (
          <section className="band">
            <h2>Open</h2>
            <ul className="plain">
              {open.map((s) => (
                <li key={s.id}>
                  <a href={s.step === "running" ? `/strategy/${s.id}` : `/manage/new/${s.id}`}>
                    {s.id}. {s.name}
                  </a>
                  <span>
                    {NEXT[s.step]}. Holds {money(s.holds)} of {money(s.mayHold)}.
                  </span>
                  <button type="button" onClick={() => closeIt(s)}>
                    Close
                  </button>
                </li>
              ))}
            </ul>
          </section>
        )}
        {owed.length > 0 && (
          <section className="band">
            <h2>Still waiting for you</h2>
            <ul className="plain">
              {owed.map((s) => (
                <li key={s.id}>
                  <a href={`/strategy/${s.id}`}>
                    {s.id}. {s.name}, closed
                  </a>
                  <span>
                    {s.bond > 0 &&
                      (snap.time >= s.bondUnlock
                        ? `${money(s.bond, 2)} deposit ready to collect. `
                        : `${money(s.bond, 2)} deposit, ready in about ${Math.ceil((s.bondUnlock - snap.time) / 3600)} h. `)}
                    {s.tranches > 0 && "Fees set aside."}
                  </span>
                </li>
              ))}
            </ul>
          </section>
        )}
        {open.length === 0 && owed.length === 0 && (
          <section className="band">
            <p>Nothing here yet. To try it with the local manager account, choose it top right.</p>
          </section>
        )}
      </main>
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}
