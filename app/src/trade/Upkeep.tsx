// things any wallet may do to keep the fund running. an action is listed only if a simulation of it just worked
import { useEffect, useState } from "react";
import { hookAbi } from "../chain/abi";
import { client, simulate, type Call } from "../chain/core";
import { num } from "../chain/math";
import { useApp } from "../live/app";
import { TxPanel, type Plan } from "../live/TxPanel";

type Chore = { key: string; name: string; does: string; reward: string; call: Call };

const WORTH_PUTTING_BACK = 50; // dollars of loose money before refill is worth a transaction

export function Upkeep() {
  const { d, snap, account } = useApp();
  const [chores, setChores] = useState<Chore[] | null>(null);
  const [plan, setPlan] = useState<Plan | null>(null);

  useEffect(() => {
    if (!account.address) return setChores(null);
    let on = true;
    const hook = { address: d.hook, abi: hookAbi } as const;
    const may: Chore[] = [];
    if (snap.pokeDue && snap.live.length > 0 && snap.mode !== 2)
      may.push({
        key: "check",
        name: "Run a check",
        does: "Scores the strategies that are ready.",
        reward: "Pays you part of the fees the fund collected since the last one.",
        call: { ...hook, functionName: "poke", args: [] },
      });
    for (const s of snap.live) {
      if (s.step === "running" || s.step === "start")
        may.push({
          key: `run-${s.id}`,
          name: `Ask ${s.id}. ${s.name} to act`,
          does: "Its own rules decide what it does.",
          reward: "No reward.",
          call: { ...hook, functionName: "run", args: [s.id, "0x"] },
        });
      may.push({
        key: `stop-${s.id}`,
        name: `Score ${s.id}. ${s.name} early`,
        does: "Its loss this period is large enough.",
        reward: "No reward.",
        call: { ...hook, functionName: "stop", args: [s.id] },
      });
      may.push({
        key: `safe-${s.id}`,
        name: `Remove ${s.id}. ${s.name}'s ranges`,
        does: "Price protection is on, so its money can be pulled out of the pool.",
        reward: "No reward.",
        call: { ...hook, functionName: "deleverage", args: [s.id] },
      });
    }
    (async () => {
      const book = await client.readContract({ ...hook, functionName: "getBook", args: [0] });
      if (num(book.cash0) * snap.price + num(book.cash1) > WORTH_PUTTING_BACK)
        may.push({
          key: "refill",
          name: "Put loose money back to work",
          does: "Moves the fund's idle tokens into its reserve position.",
          reward: "No reward.",
          call: { ...hook, functionName: "refill", args: [0] },
        });
      const works = await Promise.all(may.map((c) => simulate(account, c.call).then(() => true, () => false)));
      if (on) setChores(may.filter((_, i) => works[i]));
    })().catch(() => on && setChores([]));
    return () => {
      on = false;
    };
  }, [snap.block, account.address]);

  return (
    <section className="band">
      <h2>Help keep it running</h2>
      <p className="muted">
        Anyone may do these. None gives you control over a strategy. Each costs a transaction fee.
      </p>
      {!account.address && <p>Choose an account to see what you could do.</p>}
      {account.address && chores === null && <p>Looking…</p>}
      {chores?.length === 0 && <p>Nothing needs doing right now.</p>}
      <ul className="plain">
        {chores?.map((c) => (
          <li key={c.key}>
            <span>
              <b>{c.name}</b> {c.does} {c.reward}
            </span>
            <button
              onClick={() =>
                setPlan({
                  title: c.name,
                  review: [c.does, c.reward],
                  steps: [{ label: c.name, call: () => c.call }],
                  done: () => ["It went through."],
                })
              }
            >
              Do it
            </button>
          </li>
        ))}
      </ul>
      {plan && <TxPanel plan={plan} close={() => setPlan(null)} />}
    </section>
  );
}
