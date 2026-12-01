// the front door, kept short: a sandbox on the real price, one recorded day from our own chain, and a click-through of
// what could go wrong. every claim here is typed in by hand: check it against the contracts when they change
import { useState } from "react";
import "./landing.css";
import { DayTape } from "./DayTape";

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
          <a href="#pool">A day</a>
          <a href="#safety">Safety</a>
          <a className="l-button" href="/try">
            Try it
          </a>
        </nav>
        <h1>A new strategy may use $10,000 of a $1,000,000 fund. Making money is how it gets more.</h1>
        <p>
          People put money into one shared pool on Uniswap. Anyone can plug in a strategy that decides where that money
          sits and when it trades. A new one starts at 1% of the fund. Every few hours Canary checks it against the
          dull alternative, leaving the money spread across all prices. If the strategy made money and beat that, it may
          use more. If not, less, down to nothing.
        </p>
      </header>

      <main>
        <section id="pool" className="l-band l-tape">
          <h2>A day in the pool</h2>
          <p className="l-lead">
            A recorded run from our test chain. The white line is the pool's price. The shaded bands are where three
            strategies put the fund's money. Each hour a check runs, and the three rows at the bottom show how much of
            the fund each strategy was then allowed. On all three recorded days every strategy ended behind simply
            holding, so every allowance shrank.
          </p>
          <DayTape />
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
          This site uses a local test chain, made-up trading and test money. Settings quoted here are this setup's. The
          score has been tested on one pool with made-up edges, and nothing here has been audited.
        </p>
      </footer>
    </div>
  );
}
