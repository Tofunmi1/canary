// withdraw: pick how much of your share, see the exact tokens, then the usual transaction panel
import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { hookAbi } from "../chain/abi";
import { balances, previewWithdraw, type Amounts } from "../chain/money";
import { num } from "../chain/math";
import { why } from "../chain/words";
import { money } from "../format";
import { useApp } from "./app";
import { tokens } from "./bits";
import type { Plan } from "./TxPanel";

type Props = { close: () => void; confirm: (p: Plan) => void };

function Sheet({ title, close, submit, children }: { title: string; close: () => void; submit: (e: FormEvent) => void; children: ReactNode }) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    dialog.current?.showModal();
  }, []);
  return (
    <dialog ref={dialog} className="sheet" onCancel={close}>
      <h2>{title}</h2>
      <form onSubmit={submit}>{children}</form>
    </dialog>
  );
}

const PARTS = [25, 50, 75, 100];

export function WithdrawSheet({ close, confirm }: Props) {
  const { d, snap, account } = useApp();
  const [part, setPart] = useState(25);
  const [preview, setPreview] = useState<{ units: bigint; get: Amounts } | null>(null);
  const [error, setError] = useState("");

  useEffect(() => {
    setPreview(null);
    setError("");
    const me = account.address;
    if (!me || snap.myUnits === 0n) return;
    let on = true;
    const units = (snap.myUnits * BigInt(part)) / 100n;
    previewWithdraw(d, me, units).then(
      (get) => on && setPreview({ units, get }),
      (e) => on && setError(why(e)),
    );
    return () => {
      on = false;
    };
  }, [part, snap.block, account.address]);

  const worth = preview ? num(preview.get.t0) * snap.price + num(preview.get.t1) : 0;

  const next = async (e: FormEvent) => {
    e.preventDefault();
    if (!preview) return;
    const me = account.address!;
    const { units, get } = preview;
    const before = await balances(d, me);
    confirm({
      title: `Withdraw ${part}% of your share`,
      review: [
        `You get about ${tokens(num(get.t0), "tETH")} and ${tokens(num(get.t1), "tUSDC")}.`,
        "Withdrawing has no minimum amounts: if the pool moves before it goes through, the mix of the two tokens changes.",
        "It works even while price protection is on.",
      ],
      steps: [
        {
          label: "Withdraw",
          call: () => ({ address: d.hook, abi: hookAbi, functionName: "exit", args: [0, units, me] }),
        },
      ],
      done: async () => {
        const now = await balances(d, me);
        return [`You received ${tokens(num(now.t0 - before.t0), "tETH")} and ${tokens(num(now.t1 - before.t1), "tUSDC")}.`];
      },
    });
  };

  return (
    <Sheet title="Withdraw" close={close} submit={next}>
      <fieldset className="parts">
        <legend>How much of your share</legend>
        {PARTS.map((p) => (
          <label key={p} className={p === part ? "on" : ""}>
            <input type="radio" name="part" checked={p === part} onChange={() => setPart(p)} />
            {p === 100 ? "All" : `${p}%`}
          </label>
        ))}
      </fieldset>
      <div aria-live="polite">
        {error && <p className="bad">{error}</p>}
        {!preview && !error && <p>Working out what you'd get…</p>}
        {preview && (
          <>
            <p className="pays">
              <b>{tokens(num(preview.get.t0), "tETH")}</b> and <b>{tokens(num(preview.get.t1), "tUSDC")}</b>
            </p>
            {snap.mode !== 2 && <p className="muted">Worth about {money(worth)} at the price feed.</p>}
          </>
        )}
      </div>
      <div className="sheet-buttons">
        <button className="primary" disabled={!preview}>
          Review withdrawal
        </button>
        <button type="button" onClick={close}>
          Cancel
        </button>
      </div>
    </Sheet>
  );
}
