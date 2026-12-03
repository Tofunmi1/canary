// everything this account has: wallet, its share of the fund, its own ranges, and what it has done
import { useEffect, useState } from "react";
import { type Address } from "viem";
import { positionsAbi } from "../chain/abi";
import { simulate } from "../chain/core";
import { num, same } from "../chain/math";
import { balances, keptTokens, previewWithdraw, type Amounts } from "../chain/money";
import { amountsFor, deadline, rangeText, readPositions, type Position } from "../chain/trade";
import { why } from "../chain/words";
import { clock, money, signedMoney } from "../format";
import { useApp } from "../live/app";
import { ago, Banner, share, tokens } from "../live/bits";
import { LiquiditySheet } from "../live/LiquiditySheet";
import { WithdrawSheet } from "../live/MoneySheets";
import { TxPanel, type Plan } from "../live/TxPanel";
import { usePool } from "../trade/usePool";

export function Portfolio() {
  const { d, snap, history, account } = useApp();
  const pool = usePool();
  const [wallet, setWallet] = useState<Amounts | null>(null);
  const [out, setOut] = useState<Amounts | null>(null);
  const [positions, setPositions] = useState<Position[] | null>(null);
  const [sheet, setSheet] = useState<"in" | "out" | null>(null);
  const [plan, setPlan] = useState<Plan | null>(null);
  const [error, setError] = useState("");
  const me = account.address;

  useEffect(() => {
    setWallet(null);
    setOut(null);
    setPositions(null);
  }, [me]);

  useEffect(() => {
    if (!me || !pool) return;
    let on = true;
    Promise.all([
      balances(d, me),
      snap.myUnits > 0n ? previewWithdraw(d, me, snap.myUnits) : Promise.resolve({ t0: 0n, t1: 0n }),
      readPositions(d, me, history.ranges, pool.price),
    ]).then(
      ([w, o, p]) => {
        if (!on) return;
        setWallet(w);
        setOut(o);
        setPositions(p);
        setError("");
      },
      (e) => on && setError(why(e)),
    );
    return () => {
      on = false;
    };
  }, [me, history, pool?.price, snap.myUnits]);

  if (!me)
    return (
      <header className="surface">
        <h1>Choose an account, top right, to see what it has.</h1>
      </header>
    );
  if (!wallet || !out || !positions || !pool)
    return (
      <div className="notice">
        <p>{error || "Adding it up…"}</p>
      </div>
    );

  const value = (eth: number, usdc: number) => eth * snap.price + usdc;
  const walletValue = value(num(wallet.t0), num(wallet.t1));
  const fundValue = value(num(out.t0), num(out.t1));
  const rangeValues = positions.map((p) => value(p.eth + p.feeEth, p.usdc + p.feeUsdc));
  const rangesValue = rangeValues.reduce((a, b) => a + b, 0);
  const has = snap.myUnits > 0n;
  const yours = snap.units > 0n ? Number((snap.myUnits * 1_000_000_000n) / snap.units) / 1e9 : 0;
  const { held } = keptTokens(history.flows, me, snap.myUnits);
  const priced = snap.mode !== 2;
  const manages = snap.live.filter((s) => same(s.curator, me)).length;
  const confirm = (p: Plan) => {
    setSheet(null);
    setPlan(p);
  };

  const base = { address: d.positions, abi: positionsAbi } as const;
  const collect = (p: Position) =>
    setPlan({
      title: `Collect fees, ${rangeText(p.lo, p.hi)}`,
      review: [`About ${tokens(p.feeEth, "tETH")} and ${tokens(p.feeUsdc, "tUSDC")} go to your wallet. The range stays.`],
      steps: [{ label: "Collect fees", call: () => ({ ...base, functionName: "collect", args: [p.lo, p.hi] }) }],
      done: () => ["The fees are in your wallet."],
    });

  const remove = async (p: Position, part: number) => {
    const L = (p.L * BigInt(part)) / 100n;
    // the floor is on the principal at the price on screen, with half a percent of room
    const now = amountsFor(pool.price, p.lo, p.hi, L);
    const floor = (x: number) => BigInt(Math.max(0, Math.floor(x * 0.995 * 1e6))) * 10n ** 12n;
    try {
      const sim = await simulate(account, {
        ...base,
        functionName: "remove",
        args: [p.lo, p.hi, L, 0n, 0n, deadline(snap.time)],
      });
      const [a0, a1] = sim.result as unknown as [bigint, bigint];
      const before = await balances(d, me as Address);
      setPlan({
        title: `${part === 100 ? "Remove" : `Remove ${part}% of`} your range, ${rangeText(p.lo, p.hi)}`,
        review: [
          `You get about ${tokens(num(a0), "tETH")} and ${tokens(num(a1), "tUSDC")}, including all uncollected fees.`,
          `Without fees, never less than ${tokens(num(floor(now.eth)), "tETH")} and ${tokens(num(floor(now.usdc)), "tUSDC")}.`,
        ],
        steps: [
          {
            label: "Remove liquidity",
            call: () => ({ ...base, functionName: "remove", args: [p.lo, p.hi, L, floor(now.eth), floor(now.usdc), deadline(snap.time)] }),
          },
        ],
        done: async () => {
          const after = await balances(d, me as Address);
          return [`You received ${tokens(num(after.t0 - before.t0), "tETH")} and ${tokens(num(after.t1 - before.t1), "tUSDC")}.`];
        },
      });
    } catch (e) {
      setError(why(e));
    }
  };

  const did = [
    ...history.swaps
      .filter((s) => same(s.trader, me))
      .map((s) => ({
        time: s.time,
        text: `Swapped ${tokens(s.paid, s.zeroForOne ? "tETH" : "tUSDC")} for ${tokens(s.got, s.zeroForOne ? "tUSDC" : "tETH")}`,
      })),
    ...history.flows
      .filter((f) => same(f.who, me))
      .map((f) => ({
        time: f.time,
        text: f.kind === "in" ? `Deposited ${tokens(f.paid0, "tETH")} and ${tokens(f.paid1, "tUSDC")} in the fund` : "Withdrew from the fund",
      })),
    ...history.ranges
      .filter((r) => same(r.owner, me))
      .map((r) => ({
        time: r.time,
        text: `${r.liquidity > 0n ? "Added to" : r.liquidity < 0n ? "Removed from" : "Collected fees from"} your range, ${rangeText(r.lo, r.hi)}`,
      })),
  ].sort((a, b) => b.time - a.time);

  return (
    <>
      <header className="surface">
        <h1>
          {priced
            ? `This account has ${money(walletValue + fundValue + rangesValue)}.`
            : "The price feed is unusable, so there's no total right now."}
        </h1>
        {priced && (
          <p className="money-line">
            {money(walletValue)} in the wallet, {money(fundValue)} in the fund, {money(rangesValue)} in your own ranges.
          </p>
        )}
        <Banner />
      </header>
      <main>
        {error && <p className="warn strong band">{error}</p>}
        <section className="band">
          <h2>Wallet</h2>
          <dl className="rows">
            <dt>tETH</dt>
            <dd>
              {tokens(num(wallet.t0), "tETH")}
              {priced && ` (${money(num(wallet.t0) * snap.price)})`}
            </dd>
            <dt>tUSDC</dt>
            <dd>{tokens(num(wallet.t1), "tUSDC")}</dd>
          </dl>
          <div className="row">
            <button className="primary" onClick={() => setSheet("in")}>Add liquidity</button>
          </div>
        </section>

        <section className="band">
          <h2>Shared fund</h2>
          {has ? (
            <>
              <dl className="rows">
                <dt>Your share</dt>
                <dd>{share(yours)}</dd>
                <dt>If you withdrew everything</dt>
                <dd>
                  {tokens(num(out.t0), "tETH")} and {tokens(num(out.t1), "tUSDC")}
                  {priced && ` (${money(fundValue, 2)})`}
                </dd>
                {held && priced && (
                  <>
                    <dt>Compared with keeping your tokens</dt>
                    <dd>{signedMoney(fundValue - value(held.t0, held.t1))}</dd>
                  </>
                )}
              </dl>
              <div className="row">
                 <button onClick={() => setSheet("out")}>Withdraw</button>
              </div>
            </>
          ) : (
            <p>Nothing in the fund.</p>
          )}
        </section>

        <section className="band">
          <h2>Your own ranges</h2>
          {positions.length === 0 && <p>None open.</p>}
          {positions.map((p, i) => {
            const feeAll = value(p.feeEth + p.collectedEth, p.feeUsdc + p.collectedUsdc);
            const versus = p.kept ? value(p.eth + p.feeEth + p.collectedEth, p.usdc + p.feeUsdc + p.collectedUsdc) - value(p.kept.eth, p.kept.usdc) : null;
            const waiting = value(p.feeEth, p.feeUsdc);
            return (
              <article className="position" key={`${p.lo}:${p.hi}`}>
                <h3>{rangeText(p.lo, p.hi)}</h3>
                <p className={p.inRange ? "status in" : "status out"}>
                  {p.inRange ? "Earning: the price is inside." : "Not earning: the price is outside."}
                </p>
                <dl className="rows">
                  <dt>In it now</dt>
                  <dd>
                    {tokens(p.eth, "tETH")} and {tokens(p.usdc, "tUSDC")}
                    {priced && ` (${money(rangeValues[i] - waiting, 2)})`}
                  </dd>
                  <dt>Fees to collect</dt>
                  <dd>
                    {tokens(p.feeEth, "tETH")} and {tokens(p.feeUsdc, "tUSDC")}
                    {priced && ` (${money(waiting, 2)})`}
                  </dd>
                  {priced && (
                    <>
                      <dt>All fees earned</dt>
                      <dd>{money(feeAll, 2)}</dd>
                    </>
                  )}
                  {priced && versus !== null && (
                    <>
                      <dt>Compared with keeping your tokens, fees included</dt>
                      <dd>{signedMoney(versus)}</dd>
                    </>
                  )}
                </dl>
                <div className="row">
                  <button onClick={() => collect(p)} disabled={p.feeEth + p.feeUsdc === 0}>
                    Collect fees
                  </button>
                  <button onClick={() => remove(p, 50)}>Remove half</button>
                  <button onClick={() => remove(p, 100)}>Remove all</button>
                </div>
              </article>
            );
          })}
        </section>

        {manages > 0 && (
          <section className="band">
            <p>
              You also manage {manages === 1 ? "a strategy" : `${manages} strategies`}. Its money belongs to the fund, so
              it isn't counted here. <a href="/manage">Manage</a>
            </p>
          </section>
        )}

        <section className="band">
          <h2>What this account has done here</h2>
          {did.length === 0 && <p>Nothing yet.</p>}
          <ul className="plain">
            {did.slice(0, 20).map((x, i) => (
              <li key={i}>
                <b>{x.text}</b>
                <span>
                  {clock(x.time)} UTC, {ago(snap.time - x.time)}
                </span>
              </li>
            ))}
          </ul>
        </section>
      </main>
      {sheet === "in" && <LiquiditySheet close={() => setSheet(null)} confirm={confirm} />}
      {sheet === "out" && <WithdrawSheet close={() => setSheet(null)} confirm={confirm} />}
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </>
  );
}
