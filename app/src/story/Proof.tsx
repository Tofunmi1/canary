// can a bad manager cheat? a real one, run in front of you: a strategy whose manager only trades back and forth.
// every line below is read from a real transaction on the local chain
import { useState } from "react";
import { encodeAbiParameters, parseEventLogs } from "viem";
import { hookAbi, tokenAbi } from "../chain/abi";
import { client, rpc, send, simulate, type Call } from "../chain/core";
import { num } from "../chain/math";
import { readSnapshot, readStrategy } from "../chain/state";
import { why } from "../chain/words";
import { money } from "../format";
import { useApp } from "../live/app";
import { share } from "../live/bits";
import { playMarket } from "../live/market";

type Line = { text: string; kind?: "bad" | "good" };

const LOWEST = 4295128739n + 1n;
const HIGHEST = 1461446703485210103287273052203988822378723970342n - 1n;

// the manual strategy's own order format (BatchStrategy.Op)
const OPS = {
  type: "tuple[]",
  components: [
    { name: "isSwap", type: "bool" },
    { name: "lo", type: "int24" },
    { name: "hi", type: "int24" },
    { name: "zeroForOne", type: "bool" },
    { name: "amount", type: "int256" },
    { name: "priceLimit", type: "uint160" },
    { name: "minGot", type: "int256" },
  ],
} as const;

// one swap of the strategy's money
const swapOrder = (zeroForOne: boolean, pay: bigint) =>
  encodeAbiParameters(
    [OPS],
    [[{ isSwap: true, lo: 0, hi: 0, zeroForOne, amount: -pay, priceLimit: zeroForOne ? LOWEST : HIGHEST, minGot: -(2n ** 255n) }]],
  );

export function Proof() {
  const { d, snap, account, refresh } = useApp();
  const [lines, setLines] = useState<Line[]>([]);
  const [busy, setBusy] = useState(false);
  const [loser, setLoser] = useState<number | null>(null); // the first one, once it has been caught
  const [again, setAgain] = useState(false);
  const hook = { address: d.hook, abi: hookAbi } as const;
  const say = (text: string, kind?: Line["kind"]) => setLines((l) => [...l, { text, kind }]);

  const tx = async (call: Call) => {
    await simulate(account, call);
    const hash = await send(account, call);
    const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 100 });
    if (r.status !== "success") throw new Error("A transaction failed on the chain.");
    return r;
  };
  const now = () => readSnapshot(d, account.address);

  // a check needs a new price, so let five minutes pass first if one isn't due
  const check = async () => {
    let s = await now();
    if (!s.pokeDue) {
      await playMarket(d, s.live, "calm", false, 1);
      s = await now();
    }
    await tx({ ...hook, functionName: "poke", args: [] });
  };

  const open = async () => {
    const me = account.address!;
    const s = await now();
    const minBond = BigInt(d.minBond);
    const allowed = await client.readContract({ address: d.token1, abi: tokenAbi, functionName: "allowance", args: [me, d.hook] });
    if (allowed < minBond)
      await tx({ address: d.token1, abi: tokenAbi, functionName: "approve", args: [d.hook, minBond] });
    const amount = (((s.navWei * BigInt(d.w0)) / 10n ** 18n) * 995n) / 1000n;
    const r = await tx({ ...hook, functionName: "openSleeve", args: [0, d.batch, amount, minBond] });
    return Number(parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "SleeveOpened" })[0].args.id);
  };

  // sell, buy straight back, and again, until the contracts refuse
  const churn = async (id: number) => {
    let trades = 0;
    let lost = 0;
    let bought = 0n;
    for (; trades < 30; ) {
      const s = await client.readContract({ ...hook, functionName: "getSleeve", args: [id] });
      const selling = bought === 0n;
      const order = swapOrder(!selling, selling ? s.idle1 : bought); // sell tUSDC, then sell the tETH it got
      try {
        const r = await tx({ ...hook, functionName: "run", args: [id, order] });
        const e = parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "Session" })[0].args;
        const cost = num(e.valueBefore - e.valueAfter);
        lost += cost;
        trades++;
        const after = await client.readContract({ ...hook, functionName: "getSleeve", args: [id] });
        bought = selling ? after.idle0 - s.idle0 : 0n;
        say(`Trade ${trades}: ${money(cost, 2)} lost.`);
      } catch (e) {
        say(`Trade ${trades + 1} refused. ${why(e)}`, "good");
        break;
      }
    }
    return { trades, lost };
  };

  const run = async (second: boolean) => {
    setBusy(true);
    try {
      if (second && loser !== null) {
        await tx({ ...hook, functionName: "close", args: [loser] });
        say("The manager closes it and opens a new one, with a clean record.");
        const id = await open();
        const { trades, lost } = await churn(id);
        say(
          `Starting over didn't reset the fund's limit: ${trades === 0 ? "nothing more got through" : `only ${money(lost, 2)} more got through`}.`,
          "good",
        );
        await tx({ ...hook, functionName: "close", args: [id] });
        setAgain(true);
      } else {
        setLines([]);
        setAgain(false);
        // an earlier one still open would keep its slot
        if (loser !== null && snap.live.some((q) => q.id === loser)) await tx({ ...hook, functionName: "close", args: [loser] });
        say("A manager opens a manual strategy and gets the starting share.");
        const id = await open();
        await check();
        const before = (await readStrategy(d, id, snap.nav, snap.price)).depth;
        say(`Its record starts. It may use ${share(before)} of the fund.`);
        const { trades, lost } = await churn(id);
        if (trades === 0) {
          say("Nothing got through, so there was nothing to lose. The daily limit hasn't refilled yet.", "good");
          await tx({ ...hook, functionName: "close", args: [id] });
          setLoser(null);
          setAgain(true); // offers the day skip
        } else {
          await check();
          const s = await now();
          const after = (await readStrategy(d, id, s.nav, s.price)).depth;
          say(
            `Checked. It gave away ${money(lost, 2)}, so its limit ${after < before ? "fell" : "went"} from ${share(before)} to ${share(after)}.`,
            after < before ? "good" : "bad",
          );
          setLoser(id);
        }
      }
    } catch (e) {
      say(`Stopped: ${why(e)}`, "bad");
    }
    await refresh();
    setBusy(false);
  };

  const skipDay = async () => {
    setBusy(true);
    try {
      await rpc("evm_increaseTime", [86400]);
      await playMarket(d, snap.live, "calm", false, 1);
      say("A day passes. The fund's daily limit has refilled.");
      setLoser(null);
    } catch (e) {
      say(why(e), "bad");
    }
    await refresh();
    setBusy(false);
  };

  const loserOpen = loser !== null && snap.live.some((s) => s.id === loser);
  const blocked = !account.address
    ? "Choose an account, top right."
    : snap.mode !== 0
      ? "Price protection is on. Let the market trade first."
      : snap.live.length >= 5
        ? "All five slots are full."
        : num(snap.myCash) < num(BigInt(d.minBond))
          ? "This account needs test tUSDC for the safety deposit."
          : "";

  return (
    <section className="band proof">
      <h2>Can a bad manager cheat?</h2>
      <p>
        Try one. This manager does nothing but trade back and forth, which only loses money. Watch the record fall, and
        the fund refuse further losses, even from a fresh start.
      </p>
      <div className="row">
        <button onClick={() => run(false)} disabled={busy || !!blocked}>
          {busy ? "Running…" : lines.length ? "Run it again" : "Run a bad manager"}
        </button>
        {loserOpen && !again && (
          <button onClick={() => run(true)} disabled={busy}>
            Now start over and try again
          </button>
        )}
        {again && (
          <button onClick={skipDay} disabled={busy}>
            Skip a day (test chain)
          </button>
        )}
      </div>
      {blocked && <p className="muted">{blocked}</p>}
      <ol className="proof-log" aria-live="polite">
        {lines.map((l, i) => (
          <li key={i} className={l.kind}>
            {l.text}
          </li>
        ))}
      </ol>
      {lines.length > 0 && (
        <p className="muted">
          While the daily limit is used up, honest strategies can't swap or add to the pool either. They can still take
          money out. Losses are measured against the price feed, so a late feed could let more through.
        </p>
      )}
    </section>
  );
}
