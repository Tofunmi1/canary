import { useEffect, useId, useRef, useState, type FormEvent } from "react";
import { parseEventLogs, type Address } from "viem";
import { hookAbi, positionsAbi, tokenAbi } from "../chain/abi";
import { client } from "../chain/core";
import { num, same } from "../chain/math";
import { balances, previewDeposit, type Amounts } from "../chain/money";
import { deadline, liquidityForValue, previewAdd, rangeText } from "../chain/trade";
import { why } from "../chain/words";
import { money } from "../format";
import { go } from "../router";
import { decimal, usePool } from "../trade/usePool";
import { useApp } from "./app";
import { share, tokens } from "./bits";
import { RangePicker, rangeAround, type PriceRange } from "./RangeControls";
import type { Plan, TxStep } from "./TxPanel";

export type LiquidityMode = "fund" | "range";
type Target = { kind: "fund"; units: bigint } | { kind: "range"; lo: number; hi: number; L: bigint };
type Quote = { key: string; need?: Amounts; error?: string };
type Wallet = { owner: Address; block: bigint; have?: Amounts; error?: string };

const CHIPS = [100, 1000, 5000, 10000];
const LEGS = [["t0", "tETH"], ["t1", "tUSDC"]] as const;
const MODES = [
  ["fund", "Join the fund", "Own a share of the reserve and its strategies."],
  ["range", "Pick my own range", "Own a position at the prices you choose."],
] as const;

const upTo = (x: bigint) => (x * 1005n) / 1000n;
const fraction = (part: bigint, total: bigint) => (total > 0n ? Number(part) / Number(total) : 0);
const pair = (a: Amounts) => LEGS.filter(([key]) => a[key] > 0n).map(([key, symbol]) => tokens(num(a[key]), symbol)).join(" and ");

export function LiquiditySheet({ initialMode = "fund", close, confirm }: {
  initialMode?: LiquidityMode;
  close: () => void;
  confirm: (p: Plan) => void;
}) {
  const { d, snap, account } = useApp();
  const pool = usePool();
  const dialog = useRef<HTMLDialogElement>(null);
  const title = useId();
  const amountId = useId();
  const [mode, setMode] = useState(initialMode);
  const [wanted, setWanted] = useState("1000");
  const [range, setRange] = useState<PriceRange | null>(null);
  const [wallet, setWallet] = useState<Wallet | null>(null);
  const [quote, setQuote] = useState<Quote | null>(null);
  const [reviewing, setReviewing] = useState(false);
  const [reviewError, setReviewError] = useState("");
  const reviewRequest = useRef<symbol | null>(null);
  const me = account.address;

  useEffect(() => {
    const el = dialog.current;
    el?.showModal();
    return () => {
      reviewRequest.current = null;
      el?.close();
    };
  }, []);
  useEffect(() => {
    if (pool) setRange((r) => r ?? rangeAround(pool.price));
  }, [pool]);

  const cents = Math.round(Number(wanted) * 100);
  const amount = Number.isSafeInteger(cents) && cents > 0 ? cents / 100 : 0;
  const units = mode === "fund" && amount && snap.navWei > 0n
    ? (snap.units * BigInt(cents) * 10n ** 16n) / snap.navWei
    : 0n;
  const L = mode === "range" && pool && range && amount ? liquidityForValue(pool.price, range.lo, range.hi, amount) : null;
  const target: Target | null = units > 0n
    ? { kind: "fund", units }
    : range && L ? { kind: "range", lo: range.lo, hi: range.hi, L } : null;
  const key = target && me && pool
    ? `${me}:${snap.block}:${target.kind === "fund" ? `fund:${target.units}` : `range:${target.lo}:${target.hi}:${target.L}`}`
    : "";

  useEffect(() => {
    if (!me) return;
    let on = true;
    balances(d, me).then(
      (have) => on && setWallet({ owner: me, block: snap.block, have }),
      (e) => on && setWallet({ owner: me, block: snap.block, error: why(e) }),
    );
    return () => { on = false; };
  }, [d, me, snap.block]);

  // a new block, amount, account or range invalidates the quote immediately
  useEffect(() => {
    if (!key || !target || !me) return;
    let on = true;
    const wait = setTimeout(async () => {
      try {
        const need = target.kind === "fund"
          ? await previewDeposit(d, me, target.units)
          : await previewAdd(d, me, target.lo, target.hi, target.L);
        if (on) setQuote({ key, need });
      } catch (e) {
        if (on) setQuote({ key, error: why(e) });
      }
    }, 250);
    return () => { on = false; clearTimeout(wait); };
  }, [d, key]);

  const fresh = key && quote?.key === key ? quote : null;
  const need = fresh?.need;
  const checkingWallet = wallet?.owner === me && wallet?.block === snap.block ? wallet : null;
  const have = checkingWallet?.have;
  const shortOf = need && have ? LEGS.filter(([token]) => need[token] > have[token]).map(([, symbol]) => symbol).join(" and ") : "";
  const blocked = !me ? "Choose an account before reviewing."
    : !pool ? "Reading the pool…"
    : mode === "fund" && snap.navWei === 0n ? "The price feed is unusable, so a fund deposit can't be priced."
    : !amount ? "Enter a dollar amount of at least $0.01."
    : !target ? "This amount can't be sized for the selected position."
    : fresh?.error ? fresh.error
    : !need ? "Working out the tokens…"
    : checkingWallet?.error ? checkingWallet.error
    : !have ? "Reading your balances…"
    : shortOf ? `Not enough ${shortOf}.` : "";
  const totalUnits = snap.units + units;
  const newShare = fraction(units, totalUnits);
  const totalShare = fraction(snap.myUnits + units, totalUnits);
  const strategyPart = snap.nav > 0 ? Math.min(1, snap.live.reduce((n, s) => n + s.holds, 0) / snap.nav) : null;
  const changeRange = (r: PriceRange) => {
    if (reviewRequest.current) return;
    setReviewError("");
    setRange(r);
  };

  const review = async (e: FormEvent) => {
    e.preventDefault();
    if (reviewRequest.current || blocked || !need || !me || !target) return;
    const id = Symbol();
    reviewRequest.current = id;
    setReviewing(true);
    setReviewError("");
    const max = { t0: upTo(need.t0), t1: upTo(need.t1) };
    const spender = target.kind === "fund" ? d.hook : d.positions;
    try {
      const approvals = await Promise.all(LEGS.map(async ([k, symbol]): Promise<TxStep | null> => {
        if (max[k] === 0n) return null;
        const address = k === "t0" ? d.token0 : d.token1;
        const allowed = await client.readContract({ address, abi: tokenAbi, functionName: "allowance", args: [me, spender] });
        return allowed >= max[k] ? null : {
          label: `Approve ${symbol}`,
          call: () => ({ address, abi: tokenAbi, functionName: "approve", args: [spender, max[k]] }),
        };
      }));
      if (reviewRequest.current !== id) return;
      const caps = `The most it can take is ${pair(max)}. If it needs more, it won't go through.`;
      const steps = approvals.filter((a) => a !== null);
      if (target.kind === "fund") {
        confirm({
          title: `Deposit about ${money(amount, 2)} in the fund`,
          review: [
            `You pay about ${pair(need)}.`, caps,
            `This deposit buys ${share(newShare)} of the fund. You'll own ${share(totalShare)} in total.`,
            "You share in the reserve and strategy gains and losses. You don't pick a range.",
          ],
          steps: [...steps, {
            label: "Deposit",
            call: () => ({ address: spender, abi: hookAbi, functionName: "deposit", args: [0, target.units, max.t0, max.t1, me] }),
          }],
          done: (receipt) => {
            const [log] = parseEventLogs({ abi: hookAbi, eventName: "Deposit", logs: receipt.logs.filter((l) => same(l.address, spender)) });
            return [
              ...(log ? [`You paid ${pair({ t0: log.args.paid0, t1: log.args.paid1 })}.`] : []),
              "Your fund shares are on your Portfolio page.",
            ];
          },
        });
      } else {
        const { lo, hi, L } = target;
        confirm({
          title: `Add liquidity: ${rangeText(lo, hi)}`,
          review: [
            `You add about ${pair(need)}.`, caps,
            "You own this position. It does not buy fund shares or share in strategy gains and losses.",
            "Your token mix changes as the price moves. Your position can earn fees only while its liquidity is active.",
          ],
          steps: [...steps, {
            label: "Add liquidity",
            call: () => ({ address: spender, abi: positionsAbi, functionName: "add", args: [lo, hi, L, max.t0, max.t1, deadline(snap.time)] }),
          }],
          done: () => ["Your range is in the pool. It's on your Portfolio page."],
          then: () => go("/portfolio"),
        });
      }
    } catch (e) {
      if (reviewRequest.current === id) setReviewError(why(e));
    } finally {
      if (reviewRequest.current === id) {
        reviewRequest.current = null;
        setReviewing(false);
      }
    }
  };

  return (
    <dialog ref={dialog} className="sheet desk-sheet" aria-labelledby={title} onCancel={close}>
      <div className="desk-sheet-head">
        <div>
          <h2 id={title}>Add liquidity</h2>
          <p className="muted">tETH / tUSDC · Same pool, two ways to own it</p>
        </div>
        <dl>
          <div><dt>Pool price</dt><dd>{pool ? money(pool.price, 2) : "—"}</dd></div>
          <div><dt>Pool fee</dt><dd>{pool ? (pool.liveFee ? "Varies by swap" : `${(pool.fee * 100).toFixed(2)}%`) : "—"}</dd></div>
        </dl>
        <button type="button" className="desk-sheet-x" onClick={close}>Close</button>
      </div>

      <form onSubmit={review}>
        <fieldset className="liquidity-modes" disabled={reviewing}>
          <legend className="sr">What do you want to own?</legend>
          {MODES.map(([value, label, detail]) => (
            <label key={value}>
              <input type="radio" name="liquidity-mode" value={value} checked={mode === value} onChange={() => { setReviewError(""); setMode(value); }} />
              <span><b>{label}</b><small>{detail}</small></span>
            </label>
          ))}
        </fieldset>
        <div className="desk-sheet-body">
          <fieldset className="ticket liquidity-ticket" disabled={reviewing}>
            <legend className="sr">Liquidity quote</legend>
            {mode === "range" && pool && range && <RangePicker pool={pool} range={range} change={changeRange} L={L} />}
            <h3>How much</h3>
            <div className="chips" role="group" aria-label="Choose a dollar amount">
              {CHIPS.map((v) => (
                <button key={v} type="button" aria-pressed={amount === v} onClick={() => { setReviewError(""); setWanted(String(v)); }}>
                  {money(v)}
                </button>
              ))}
            </div>
            <div className="leg typed">
              <label htmlFor={amountId}>Dollar target</label>
              <div className="leg-row">
                <input id={amountId} inputMode="decimal" autoComplete="off" placeholder="0" value={wanted}
                  onChange={(e) => { setReviewError(""); setWanted(decimal(e.target.value)); }} />
                <b>USD</b>
              </div>
            </div>

            <h3>Tokens you add</h3>
            <dl className="liquidity-quote">
              {LEGS.map(([token, symbol]) => (
                <div key={token}>
                  <dt>{symbol}</dt>
                  <dd className="quote-pay">{need ? tokens(num(need[token]), symbol) : "—"}</dd>
                  <dd className="muted">Wallet: {have ? tokens(num(have[token]), symbol) : "—"}</dd>
                </div>
              ))}
            </dl>
            <p className="muted">You pay in tokens, not dollars. The amounts can move with the pool.</p>

            {mode === "fund" && strategyPart !== null && (
              <p className="muted">Right now {share(strategyPart)} of the fund is with strategies. The rest is in reserve and cash. You get a share of both.</p>
            )}
            {mode === "fund" && need && (
              <dl className="detail liquidity-detail">
                <dt>Share this deposit buys</dt><dd>{share(newShare)}</dd>
                <dt>Your total share after</dt><dd>{share(totalShare)}</dd>
              </dl>
            )}
            <div aria-live="polite">
              {(blocked || reviewError) && <p className={shortOf || fresh?.error || reviewError ? "warn strong" : "muted"}>{reviewError || blocked}</p>}
              {shortOf && <p className="muted">On this local chain you can <a href="/house">get test tokens</a>.</p>}
            </div>
            <div className="sheet-buttons">
              <button className="primary go" disabled={!!blocked || reviewing}>{reviewing ? "Preparing review…" : mode === "fund" ? "Review deposit" : "Review range"}</button>
              <button type="button" onClick={close}>Cancel</button>
            </div>
          </fieldset>

        </div>
      </form>
    </dialog>
  );
}
