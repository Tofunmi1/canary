// the two ways to put money to work, side by side, and what the fund is made of
import { useState } from "react";
import { num, same } from "../chain/math";
import { money } from "../format";
import { useApp } from "../live/app";
import { Banner, share } from "../live/bits";
import { LiquiditySheet, type LiquidityMode } from "../live/LiquiditySheet";
import { WithdrawSheet } from "../live/MoneySheets";
import { TxPanel, type Plan } from "../live/TxPanel";

const COMPARE: [string, string, string][] = [
  ["Who picks the prices", "Nobody: the reserve covers all prices. Strategies pick for their small parts.", "You."],
  ["When it earns fees", "Whenever the pool trades, through the reserve.", "Only while the price is inside your range."],
  ["What you put in", "Both tokens, in the mix the fund holds.", "Both tokens, or one if your range is all above or below the price."],
  ["Who else can affect it", "Strategy managers use parts of the fund and can lose them.", "Only the market."],
  ["Fees to others", "Managers can take a part of qualifying gains.", "No manager."],
  ["Getting out", "Withdraw some or all of your share. The token mix can change.", "Remove some or all of your position. You get the tokens it holds."],
];

export function Earn({ initialMode }: { initialMode?: LiquidityMode }) {
  const { d, snap, history, account } = useApp();
  const [sheet, setSheet] = useState<"in" | "out" | null>(initialMode ? "in" : null);
  const [mode, setMode] = useState<LiquidityMode | undefined>(initialMode);
  const add = (m: LiquidityMode) => {
    setMode(m);
    setSheet("in");
  };
  const [plan, setPlan] = useState<Plan | null>(null);
  const has = snap.myUnits > 0n && !!account.address;
  const yours = snap.units > 0n ? Number((snap.myUnits * 1_000_000_000n) / snap.units) / 1e9 : 0;
  const inStrategies = snap.live.reduce((a, s) => a + s.holds, 0) / snap.nav;
  const ranges = new Set(history.ranges.filter((r) => same(r.owner, account.address)).map((r) => `${r.lo}:${r.hi}`)).size;
  const confirm = (p: Plan) => {
    setSheet(null);
    setPlan(p);
  };

  return (
    <>
      <header className="surface">
        <h1>Two ways to earn trading fees. Both can lose money.</h1>
        <p>
          Same tETH/tUSDC pool. Fund shares ride on strategies that start at 1% and earn more only by beating a plain full range
          position, and you can withdraw both tokens any time, even in price protection. Your own range earns fees only while the
          price is inside it.
        </p>
        <Banner />
      </header>
      <main>
        <section className="ways">
          <div>
            <h2>The shared fund</h2>
            <p>
              You deposit tETH and tUSDC and get shares. Your shares are a slice of everything the fund holds. Most of
              the fund sits in one position that covers every price, so it earns fees from every swap. A few strategies
              each run a small part of it and can win or lose that part. You don't pick them and there's nothing to set.
            </p>
            <p className="fact">
              The fund is worth <b>{money(snap.nav)}</b>.{" "}
              {inStrategies < 0.0005 ? "Almost all of it" : `${share(1 - inStrategies)} of it`} sits across all prices.
            </p>
            {has && (
              <p>
                You own <b>{share(yours)}</b>, about {money(yours * snap.nav)}.
              </p>
            )}
            <div className="row">
              <button className="primary" onClick={() => add("fund")}>
                Join the fund
              </button>
              {has && <button onClick={() => setSheet("out")}>Withdraw</button>}
            </div>
            {!account.address && <p className="muted">Choose an account, top right.</p>}
          </div>
          <div>
            <h2>Your own range</h2>
            <p>
              Choose the prices your money works between. A narrower range takes a bigger part of the fees while the price
              is inside, earns nothing outside, and changes more as the price moves.
            </p>
            <p className="fact">
              tETH is <b>{money(snap.price)}</b> now. A range you choose now works around that price.
            </p>
            {ranges > 0 && (
              <p>
                You've used {ranges === 1 ? "1 range" : `${ranges} ranges`}. <a href="/portfolio">See your portfolio</a>.
              </p>
            )}
            <div className="row">
              <button className="primary" onClick={() => add("range")}>
                Choose my range
              </button>
            </div>
          </div>
        </section>

        <section className="band">
          <details>
          <summary>
            <h2 style={{ display: "inline" }}>How they differ</h2>
          </summary>
          <table className="compare">
            <thead>
              <tr>
                <th></th>
                <th>Shared fund</th>
                <th>Your own range</th>
              </tr>
            </thead>
            <tbody>
              {COMPARE.map(([q, a, b]) => (
                <tr key={q}>
                  <th scope="row">{q}</th>
                  <td data-way="Shared fund">{a}</td>
                  <td data-way="Your own range">{b}</td>
                </tr>
              ))}
            </tbody>
          </table>
          </details>
        </section>

        <section className="band">
          <h2>What's in the fund</h2>
          <p>
            It's worth {money(snap.nav)}. <b>{share(1 - inStrategies)}</b> is in the reserve, <b>{share(inStrategies)}</b>{" "}
            is with strategies. A new strategy may hold {share(num(BigInt(d.w0)))}.
          </p>
          <div className="split" role="img" aria-label={`${share(inStrategies)} with strategies, the rest in reserve`}>
            {inStrategies > 0 && <i style={{ width: `${inStrategies * 100}%` }} />}
          </div>
          {snap.live.length > 0 && (
            <ul className="plain">
              {snap.live.map((s) => (
                <li key={s.id}>
                  <a href={`/strategy/${s.id}`}>
                    {s.id}. {s.name}
                  </a>
                  <span>
                    holds {money(s.holds)}, may hold {share(s.depth)} of the fund
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="band">
          <h2>Before you deposit in the fund</h2>
          <ul className="risks">
            <li>
              <b>You can lose money.</b> The fund holds tETH and tUSDC in a trading pool, so price moves change what you
              own.
            </li>
            <li>
              <b>You don't choose strategies.</b> Anyone can open one in a free slot by posting a safety deposit. If it
              loses, what it owes comes out of that deposit first, and whatever is left over is forgiven and recorded.
            </li>
            <li>
              <b>Losses from trading are limited, not prevented.</b> A strategy that loses sees its record fall, and there's
              a daily limit on what runs can lose. It's measured against the price feed, so a late feed can let more
              through.
            </li>
            <li>
              <b>A good record isn't proof</b> of skill or profit. This is a local test
              with test money.
            </li>
          </ul>
        </section>
      </main>
      {sheet === "in" && <LiquiditySheet initialMode={mode} close={() => setSheet(null)} confirm={confirm} />}
      {sheet === "out" && <WithdrawSheet close={() => setSheet(null)} confirm={confirm} />}
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}
