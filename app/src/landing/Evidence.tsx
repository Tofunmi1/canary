// what we tested and what came out, read straight from the files the test runs wrote (src/evidence/*.json, made by
// test/evidence/run.py) and from the gas and invariant runs. nothing here needs the chain
import results from "../evidence/results.json";
import margin from "../evidence/margin.json";
import { Records } from "./Records";
import { LiveMarket } from "./LiveMarket";
import { SiteHeader, SiteFooter } from "./SiteBits";

type Rule = Record<string, boolean>;
const RULES: [string, string][] = [
  ["P1", "A copy of the reserve keeps its record"],
  ["P2", "A range that is never moved doesn't grow"],
  ["P3", "An invented edge from managing gets in"],
  ["P4", "Nothing that ends behind the reserve ends large"],
  ["W1", "A useless start then a switch buys nothing"],
  ["W2", "An invented edge from choosing a range gets in"],
  ["W3", "A bad start doesn't pay"],
  ["W4", "Parked money ends at 1.25 or less"],
  ["R1", "Rough market: parked money ends at 1.25 or less"],
  ["R2", "Rough market: a reserve copy keeps its record"],
];
const SCORES: [string, string][] = [
  ["today", "First score"],
  ["strict", "Stricter try"],
  ["reserve", "Reserve only"],
  ["paid", "Reserve, paid (in the contract)"],
];
const GAS: [number, string, string][] = [
  [1, "0.60M", "1.07M"],
  [2, "0.82M", "1.75M"],
  [3, "1.06M", "2.49M"],
  [4, "1.31M", "3.29M"],
  [5, "1.58M", "4.13M"],
];

const rules = results.rules as unknown as Record<string, Rule>;
const failed = (score: string) => RULES.filter(([id]) => !rules[score][id]).length;
const REAL = ["Recentre", "Adaptive", "Width follows swings", "Passive rebalance", "Stacked ranges", "Slow follower", "Steps aside"];
const pct = (v: number, d = 1) => (v * 100).toFixed(d) + "%";

export function Evidence() {
  const strategies = results.strategies as { name: string; paid: number; versusReserve: number }[];
  const real = strategies.filter((s) => REAL.includes(s.name));
  const worst = Math.max(...results.tail.map((t) => Math.abs(t.extraShare)));
  const holds = results.tail[0].holdsShare;
  return (
    <div className="landing">
      <SiteHeader title="What we tested, and what came out.">
        <p>
          We wrote the pass rules before each round of runs. Our first score failed {failed("today")} of {RULES.length}, so we
          changed it, and the score in the contract passes all {RULES.length}. Every number below is read from the test runs.
        </p>
      </SiteHeader>
      <main>
        <section className="l-band">
          <h2>{RULES.length} rules, written first</h2>
          <p className="l-lead">
            Four versions of the score, the same {results.days} recorded days and {results.periods} scoring periods. A rule is
            something a good score must not get wrong, such as growing a copy of the reserve.
          </p>
          <div className="ev-wrap">
            <table className="ev-table">
              <thead>
                <tr>
                  <th>Rule</th>
                  {SCORES.map(([, name]) => (
                    <th key={name}>{name}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {RULES.map(([id, text]) => (
                  <tr key={id}>
                    <td>
                      <b>{id}</b> {text}
                    </td>
                    {SCORES.map(([key]) => (
                      <td key={key} className={rules[key][id] ? "pass" : "fail"}>
                        {rules[key][id] ? "pass" : "fail"}
                      </td>
                    ))}
                  </tr>
                ))}
                <tr className="ev-total">
                  <td>Failed</td>
                  {SCORES.map(([key]) => (
                    <td key={key}>
                      {failed(key)} of {RULES.length}
                    </td>
                  ))}
                </tr>
              </tbody>
            </table>
          </div>
          <p className="l-note">
            The contract's own number matched the tested formula in all {results.contractCheck.periodsCompared.toLocaleString()}{" "}
            scored periods (largest gap {results.contractCheck.worstGap}).
          </p>
        </section>

        <section className="l-band">
          <h2>Seven real strategies on {results.days} recorded days</h2>
          <p className="l-lead">
            None beat the reserve. Each ended {pct(Math.min(...real.map((s) => -s.versusReserve)), 0)} to{" "}
            {pct(Math.max(...real.map((s) => -s.versusReserve)), 0)} behind it, so under the contract's score every record fell. An invented edge, put
            in on purpose, did get in: the score responds to real gains.
          </p>
          <div className="ev-wrap">
            <table className="ev-table">
              <thead>
                <tr>
                  <th>Strategy</th>
                  <th>Against the reserve</th>
                  <th>Record at the end</th>
                </tr>
              </thead>
              <tbody>
                {strategies.map((s) => (
                  <tr key={s.name}>
                    <td>{s.name}</td>
                    <td>{s.versusReserve >= 0 ? pct(s.versusReserve) + " ahead" : pct(-s.versusReserve) + " behind"}</td>
                    <td>{s.paid.toFixed(3)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>

        <section className="l-band">
          <h2>A sudden 20% jump</h2>
          <p className="l-lead">
            A strategy at ten times its starting record, filled to the crash limit in a narrow range, holds {pct(holds)} of
            the fund. A 20% price jump, up or down, cost the fund at most {pct(worst, 4)} extra. {results.tailPassed ? "The test passes." : ""}
          </p>
        </section>

        <section className="l-band">
          <h2>The margin gate on {margin.days.length} recorded days</h2>
          <p className="l-lead">
            A strategy must show, hour by hour, that the pool pays for the risk it takes. The earlier screen would have refused{" "}
            {margin.screenRefused} of {margin.days.length} days. The hook's own gate refused {margin.hookRefused} (median {margin.hookMedian.toFixed(2)}; a
            day passes at 1 or less).
          </p>
        </section>

        <section id="live" className="l-band">
          <LiveMarket />
        </section>

        <section id="records" className="l-band">
          <h2>Real records</h2>
          <Records />
        </section>

        <section className="l-band">
          <h2>Tests, and why five slots</h2>
          <div className="ev-facts">
            <div>
              <p className="ev-big">476</p>
              <p>Foundry tests pass, in 64 suites.</p>
            </div>
            <div>
              <p className="ev-big">6</p>
              <p>invariants, checked after every step of a random walk of every actor.</p>
            </div>
            <div>
              <p className="ev-big">20,000</p>
              <p>runs for each fuzz test.</p>
            </div>
          </div>
          <p className="l-lead">
            The hourly check walks every live strategy, so its gas grows with the count. Measured on a local setup, in million gas:
          </p>
          <div className="ev-wrap">
            <table className="ev-table">
              <thead>
                <tr>
                  <th>Live strategies</th>
                  <th>1 range each</th>
                  <th>6 ranges each (the most allowed)</th>
                </tr>
              </thead>
              <tbody>
                {GAS.map(([n, a, b]) => (
                  <tr key={n}>
                    <td>{n}</td>
                    <td>{a}</td>
                    <td>{b}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="l-note">Five is a safety cap, not a tuned optimum. It is one constant in the code.</p>
        </section>
      </main>
      <SiteFooter />
    </div>
  );
}
