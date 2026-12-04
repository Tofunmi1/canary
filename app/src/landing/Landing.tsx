// the front door, kept short: a sandbox on the real price, one recorded day from our own chain, and a click-through of
// what could go wrong. every claim here is typed in by hand: check it against the contracts when they change
import { useState } from "react";
import "./landing.css";
import { DayTape } from "./DayTape";
import { Records } from "./Records";

// what the system does, one line each, in the words a depositor or a strategy author would use
const CAN: [string, string][] = [
  ["Starts every strategy at 1%", "A new strategy may use $10,000 of a $1,000,000 fund. Nobody has to trust it first."],
  ["Scores it against doing nothing", "Every few hours the strategy's result is compared with a plain full-range position in the same pool, over the same time."],
  ["Grows or shrinks the limit", "Beat the reserve and make money and the limit rises, up to 50 times the start. Fall behind and it shrinks, and money is pulled back."],
  ["Runs up to five strategies at once", "Each in its own slot, sized by its own record. A weak one can't use another one's allowance."],
  ["Holds real Uniswap v4 positions", "Ranges sit in the real pool, so they earn the pool's fees and take its swaps. Nothing is a copy or a paper trade."],
  ["Keeps strategies honest", "While one acts, the pool must stay within 1% of an outside price feed. It can lose at most 2% of its money a period."],
  ["Lets you leave any time", "Exit pays you back in the same tokens, never needs the price feed, and works even when protection is on."],
  ["Protects itself when the feed fails", "A stale price puts the fund in price protection: strategies pause, withdrawals still work."],
  ["Takes a fee only for management", "A share of fees goes to the strategy's author and vests over 21 days, and unvested fees are burned if its record drops."],
];

// [what goes wrong, what stops it, what it doesn't stop]
const GUARDS: [string, string, string][] = [
  [
    "A strategy takes the money",
    "It never holds it. It can only place ranges and swap in this pool, and can't spend more than it was given.",
    "A bad strategy can still trade it badly.",
  ],
  [
    "It trades at a rigged price",
    "While it acts, the pool must stay within 1% of an outside price feed.",
    "A feed that is late shows an old price.",
  ],
  [
    "It bleeds money by trading",
    "Each scoring period, a strategy can give away at most 2% of its own money. The whole fund can lose at most 0.005% a day to strategy runs, however many strategies or fresh starts.",
    "Losses are measured against the feed. A late feed can let more through.",
  ],
  [
    "The price jumps 20%",
    "Ranges are capped so that, in the contract's model, one strategy's jump costs the fund at most 0.05% more than an all-price position would. A narrow strategy can have only about 0.54% of the fund in the pool.",
    "Ordinary price moves still change what the fund is worth.",
  ],
  [
    "The price feed fails",
    "Strategies can't be opened, given money or run. Anyone can pull their ranges out. Withdrawals keep working.",
    "It doesn't protect the value of what's in the pool.",
  ],
  [
    "A manager loses and starts over",
    "The record falls, and the daily limit belongs to the fund, so a new record doesn't reset it.",
    "One strategy can use up the day's limit and block the others from trading. They can still get out.",
  ],
];

function WhatCouldGoWrong() {
  const [at, setAt] = useState(0);
  const [what, stops, doesnt] = GUARDS[at];
  return (
    <div className="guard">
      <div className="guard-list" role="tablist" aria-label="Ways it can go wrong">
        {GUARDS.map(([name], i) => (
          <button key={name} role="tab" aria-selected={i === at} onClick={() => setAt(i)}>
            {name}
          </button>
        ))}
      </div>
      <div className="guard-card" role="tabpanel" aria-live="polite">
        <h3>{what}</h3>
        <p>
          <b>What stops it.</b> {stops}
        </p>
        <p className="guard-not">
          <b>What it doesn't stop.</b> {doesnt}
        </p>
      </div>
    </div>
  );
}

export function Landing() {
  return (
    <div className="landing">
      <header className="l-surface">
        <nav>
          <a className="l-mark" href="/">
            CANARY
          </a>
          <a href="#pool">Backtest</a>
          <a href="#records">Records</a>
          <a href="#can">What it does</a>
          <a href="/evidence">Evidence</a>
          <a href="/replay">Replay</a>
          <a href="#safety">Safety</a>
          <a className="l-button" href="/try">
            Try it
          </a>
        </nav>
        <h1>Backtest your Uniswap v4 liquidity strategy.</h1>
        <p>
          Run it on past market data through the same contracts that manage the fund, see the record it would have earned, then give it
          1% of the fund to prove it. Beat a plain position and its limit grows. Fall behind and it shrinks.
        </p>
        <p className="l-cta">
          <a className="l-button" href="#pool">
            Replay a day
          </a>{" "}
          <a className="l-button" href="/replay">
            Backtest a band
          </a>
        </p>
      </header>

      <main>
        <section id="pool" className="l-band l-tape">
          <h2>Backtest a real day</h2>
          <p className="l-lead">
            Real recorded days of the Uniswap USDC/ETH 0.05% pool: every swap that happened, replayed through the real Canary
            contracts on a local chain. Choose a range day, where ETH went nowhere, or a trend day, where it moved. The white line is the
            pool's price. The shaded bands are where three strategies put the fund's money. Each hour a check runs, and the three rows
            at the bottom show how much of the fund each strategy was then allowed.
          </p>
          <DayTape />
        </section>

        <section id="records" className="l-band">
          <h2>Two real records</h2>
          <p className="l-lead">
            The same rule, on two kinds of pool. On a volatile ETH day, nothing beat the reserve and every limit fell. On a pegged
            pair, a band that never moves earned its limit.
          </p>
          <Records />
        </section>

        <section id="can" className="l-band">
          <h2>What Canary does</h2>
          <p className="l-lead">One shared fund, a rule for who gets to use it, and ways out that don't depend on anyone.</p>
          <ul className="can">
            {CAN.map(([t, b]) => (
              <li key={t}>
                <h3>{t}</h3>
                <p>{b}</p>
              </li>
            ))}
          </ul>
        </section>

        <section id="safety" className="l-band">
          <h2>What could go wrong</h2>
          <p className="l-lead">Pick one. Each says what stops it, and what nothing stops.</p>
          <WhatCouldGoWrong />
        </section>
      </main>

      <footer className="l-foot">
        <h2>See a strategy earn or lose its limit.</h2>
        <a className="l-button dark" href="/try">
          Try it
        </a>
        <p>
          This site runs a test chain inside your browser, with test money. Settings quoted here are this setup's. The
          score has been tested on one pool with made-up edges.
        </p>
      </footer>
    </div>
  );
}
