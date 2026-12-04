// every transaction goes through this: review, wallet, pending, what changed. nothing is offered for signing unless
// a simulation of it just worked
import { useEffect, useRef, useState } from "react";
import type { Hex, TransactionReceipt } from "viem";
import { client, send, simulate, type Call } from "../chain/core";
import { short } from "../chain/math";
import { why } from "../chain/words";
import { useApp } from "./app";

export type TxStep = {
  label: string; // the button, and the name of the step
  call: () => Call;
  after?: (receipt: TransactionReceipt) => void; // for a later step that needs something from this one
};

export type Plan = {
  title: string;
  review: string[];
  steps: TxStep[];
  go?: string; // set to run every step from one button with this name. each is still simulated first, and a wallet
  // still asks for each one
  done: (receipt: TransactionReceipt) => Promise<string[]> | string[];
  then?: () => void; // after the person closes a finished panel
};

type Phase =
  | { at: "checking" }
  | { at: "blocked"; why: string }
  | { at: "ready" }
  | { at: "wallet" }
  | { at: "pending"; hash: Hex }
  | { at: "failed"; why: string; hash?: Hex }
  | { at: "done"; lines: string[]; hash: Hex };

export function TxPanel({ plan, close }: { plan: Plan; close: () => void }) {
  const { account, refresh } = useApp();
  const [i, setI] = useState(0);
  const [phase, setPhase] = useState<Phase>({ at: "checking" });
  const dialog = useRef<HTMLDialogElement>(null);
  const primary = useRef<HTMLButtonElement>(null); // the button that does the thing: it gets the keyboard focus once it appears
  const closer = useRef<HTMLButtonElement>(null);
  const step = plan.steps[i];

  useEffect(() => {
    dialog.current?.showModal();
  }, []);

  const check = async () => {
    setPhase({ at: "checking" });
    if (!account.address) return setPhase({ at: "blocked", why: "Choose an account first." });
    try {
      await simulate(account, step.call());
      setPhase({ at: "ready" });
    } catch (e) {
      setPhase({ at: "blocked", why: why(e) });
    }
  };
  useEffect(() => {
    // showModal() focuses the first button there is, and while the trial run is still going that is Cancel. so Enter would cancel
    if (phase.at === "ready") primary.current?.focus();
    if (phase.at === "done") closer.current?.focus();
  }, [phase.at, i]);
  const running = useRef(false); // in the middle of a one button run: the next step is already being sent
  useEffect(() => {
    if (!running.current) check();
  }, [i, account.address]);

  const sign = async (n: number) => {
    let hash: Hex | undefined;
    try {
      const call = plan.steps[n].call();
      await simulate(account, call); // things may have moved while this sat open
      setPhase({ at: "wallet" });
      hash = await send(account, call);
      setPhase({ at: "pending", hash });
      let replaced = "";
      const receipt = await client.waitForTransactionReceipt({
        hash,
        pollingInterval: 300,
        onReplaced: (r) => {
          hash = r.transaction.hash;
          if (r.reason !== "repriced") replaced = r.reason;
        },
      });
      if (replaced) return setPhase({ at: "failed", why: `The transaction was ${replaced} in your wallet.`, hash });
      if (receipt.status !== "success")
        return setPhase({ at: "failed", why: "The chain rejected it. Nothing changed except the gas spent.", hash });
      plan.steps[n].after?.(receipt);
      await refresh();
      if (n + 1 === plan.steps.length) return setPhase({ at: "done", lines: await plan.done(receipt), hash });
      if (!plan.go) return setI(n + 1);
      running.current = true;
      setI(n + 1);
      await sign(n + 1);
    } catch (e) {
      setPhase({ at: "failed", why: why(e), hash });
    }
  };

  const busy = phase.at === "wallet" || phase.at === "pending" || (phase.at === "checking" && running.current);
  const finish = () => {
    close();
    if (phase.at === "done") plan.then?.();
  };

  return (
    <dialog ref={dialog} className="sheet" onCancel={(e) => (busy ? e.preventDefault() : finish())}>
      <h2>{phase.at === "done" ? "Done" : plan.title}</h2>
      {phase.at !== "done" && (
        <ul>
          {plan.review.map((r) => (
            <li key={r}>{r}</li>
          ))}
        </ul>
      )}
      {plan.steps.length > 1 && phase.at !== "done" && (
        <ol className="tx-steps">
          {plan.steps.map((s, n) => (
            <li key={s.label} className={n < i ? "ok" : n === i ? "now" : ""}>
              {s.label}
              {n < i && ": done"}
            </li>
          ))}
        </ol>
      )}

      <div aria-live="polite">
        {phase.at === "checking" && <p>Trying it first…</p>}
        {phase.at === "blocked" && (
          <p className="bad">
            <b>It wouldn't go through.</b> {phase.why}
          </p>
        )}
        {phase.at === "wallet" && <p>Confirm in your wallet…</p>}
        {phase.at === "pending" && <p>Sent. Waiting for the chain. {short(phase.hash)}</p>}
        {phase.at === "failed" && <p className="bad">{phase.why}</p>}
        {phase.at === "done" && (
          <>
            {phase.lines.map((l) => (
              <p key={l}>{l}</p>
            ))}
            <p className="muted">Transaction {short(phase.hash)}</p>
          </>
        )}
      </div>

      <div className="sheet-buttons">
        {phase.at === "ready" && (
          <button ref={primary} className="primary" onClick={() => sign(i)}>
            {plan.go && i === 0 ? plan.go : step.label}
          </button>
        )}
        {(phase.at === "blocked" || phase.at === "failed") && (
          <button
            onClick={() => {
              running.current = false;
              check();
            }}
          >
            Try again
          </button>
        )}
        <button ref={closer} onClick={finish} disabled={busy}>
          {phase.at === "done" ? "Close" : "Cancel"}
        </button>
      </div>
    </dialog>
  );
}
