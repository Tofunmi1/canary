// every strategy, in its slot. depth = how much of the fund its record allows
import { num } from "../chain/math";
import type { Strategy } from "../chain/state";
import { money } from "../format";
import { Upkeep } from "../trade/Upkeep";
import { useApp } from "../live/app";
import { ago, Banner, SandboxNote, share } from "../live/bits";

const SLOTS = 5;
const WAITING: Partial<Record<Strategy["step"], string>> = {
  setup: "needs setting up",
  place: "needs placing",
  start: "waiting for first check",
};

export function Strategies() {
  const { d, snap, history } = useApp();
  const start = num(BigInt(d.w0));
  const used = snap.live.reduce((a, s) => a + s.holds, 0) / snap.nav;
  const allowed = snap.live.reduce((a, s) => a + s.depth, 0); // the limits added up: what they may hold, not what they hold
  const full = snap.live.length >= SLOTS;
  const closed = [...history.byId.values()].filter((p) => p.closed !== null);
  const deepest = Math.max(start, ...snap.live.map((s) => s.depth));
  const floor = Math.max(start * 2, deepest * 1.2);

  const wait = snap.lastPoke + d.cooldown - snap.time;
  const checkLine = !snap.live.length
    ? ""
    : snap.lastPoke === 0
      ? "No check has run yet."
      : `Last check ${ago(snap.time - snap.lastPoke)}.`;
  const nextLine = !snap.live.length || snap.mode === 2 ? "" : snap.pokeDue
    ? "A new one can run, see below."
    : wait > 0
      ? `The next can run in ${Math.ceil(wait / 60)} min of chain time.`
      : "The next needs a new price from the feed.";

  return (
    <>
      <header className="surface">
        <h1>
          {snap.live.length === 0
            ? `No strategies yet. The ${money(snap.nav)} fund is all in its reserve.`
            : `${snap.live.length === 1 ? "1 strategy holds" : `${snap.live.length} strategies hold`} ${share(used)} of a ${money(snap.nav)} fund, and may hold up to ${share(allowed)}.`}
        </h1>
        <p className="money-line">
          In this fund a new strategy may hold {share(start)}, and up to five run at once. Each box below is a limit: the most that
          strategy may hold. What it holds now is smaller, because its manager has to put the money in. Each check scores it against
          a full range position and moves its limit, up to 50 times the start. {checkLine} {nextLine}
        </p>
        <div className="actions">
          {snap.live.length > 0 && (
            <a className="button primary" href="/try">
              Test them against a market
            </a>
          )}
          {!full && snap.mode === 0 && (
            <a className="button" href="/manage/new">
              Send a strategy in
            </a>
          )}
          {full && <span>All five slots are full.</span>}
        </div>
        <SandboxNote />
        <Banner />
      </header>

      <main>
        <section className="mine" aria-label="The five strategy slots">
          <p className="mine-note">Deeper means a bigger share of the fund allowed. Choose a strategy to see what it did.</p>
          <div className="slots">
            <div className="start-line" style={{ ["--d" as string]: start / floor }}>
              <span>{share(start)} start</span>
            </div>
            {Array.from({ length: SLOTS }, (_, i) => {
              const s = snap.live[i];
              if (!s)
                return (
                  <div className="slot free" key={`free-${i}`}>
                    {i === snap.live.length && snap.mode === 0 ? <a href="/manage/new">+ Send one in</a> : <span>Empty</span>}
                  </div>
                );
              const past = history.byId.get(s.id);
              const moved = past?.moves.at(-1);
              return (
                <a
                  className="slot taken"
                  key={s.id}
                  href={`/strategy/${s.id}`}
                  style={{ ["--d" as string]: Math.min(1, s.depth / floor) }}
                >
                  <i className="cable" />
                  <span className="pod">
                    <b>{share(s.depth)}</b>
                    <small>allowed</small>
                    <strong>
                      {s.id}. {s.name}
                    </strong>
                    <small>
                      {WAITING[s.step] ?? (moved ? `last moved ${ago(snap.time - moved)}` : "hasn't moved yet")}
                    </small>
                    <small>
                      holds {money(s.holds)}, {money(s.inPool)} in the pool
                    </small>
                  </span>
                </a>
              );
            })}
          </div>
        </section>

        <Upkeep />

        {closed.length > 0 && (
          <details className="band">
            <summary>Closed strategies ({closed.length})</summary>
            <ul>
              {closed.map((p) => (
                <li key={p.id}>
                  <a href={`/strategy/${p.id}`}>Strategy {p.id}</a>
                </li>
              ))}
            </ul>
          </details>
        )}
      </main>
    </>
  );
}
