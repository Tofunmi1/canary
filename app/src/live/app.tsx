// what every live page shares: the deployment, who is connected, and the latest read of the chain
import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { client, connect, inPage, loadDeployment, type Account, type Deployment, type Who } from "../chain/core";
import { readHistory, type History } from "../chain/history";
import { readSnapshot, type Snapshot } from "../chain/state";
import { why } from "../chain/words";

type Shared = {
  d: Deployment;
  account: Account;
  choose: (w: Who) => Promise<void>;
  accountError: string;
  snap: Snapshot;
  history: History;
  stale: string; // set when the latest read failed and what's on screen is old
  refresh: () => Promise<void>;
};

const Ctx = createContext<Shared | null>(null);
export const useApp = () => useContext(Ctx)!;

const saved = (): Who => {
  try {
    const w = localStorage.getItem("canary.who");
    if (w === "newcomer" || w === "curator" || w === "depositor" || w === "none") return w;
  } catch {}
  return "newcomer";
};

export function Live({ children, shell }: { children: ReactNode; shell: (body: ReactNode) => ReactNode }) {
  const [d, setD] = useState<Deployment | null>(null);
  const [account, setAccount] = useState<Account>({ who: "none", address: null });
  const [accountError, setAccountError] = useState("");
  const [data, setData] = useState<{ snap: Snapshot; history: History } | null>(null);
  const [problem, setProblem] = useState("");
  const [stale, setStale] = useState("");
  const turn = useRef(0);

  const choose = useCallback(
    async (who: Who) => {
      if (!d) return;
      try {
        setAccount(await connect(d, who));
        setAccountError("");
        try {
          localStorage.setItem("canary.who", who);
        } catch {}
      } catch (e) {
        setAccountError(why(e));
      }
    },
    [d],
  );

  useEffect(() => {
    loadDeployment().then(setD, (e) => {
      console.error("could not start:", JSON.stringify(e, Object.getOwnPropertyNames(e ?? {})).slice(0, 900));
      setProblem(e.message === "stale" || e.message === "missing" ? "setup" : "offline");
    });
  }, []);
  useEffect(() => {
    if (d) choose(saved());
  }, [d, choose]);

  const refresh = useCallback(async () => {
    if (!d) return;
    const mine = ++turn.current;
    try {
      const [snap, history] = await Promise.all([readSnapshot(d, account.address), readHistory(d)]);
      if (mine !== turn.current) return; // an older read finishing late
      setData({ snap, history });
      setStale("");
    } catch (e) {
      if (mine === turn.current) setStale(why(e));
    }
  }, [d, account.address]);

  // read again whenever the chain moves
  useEffect(() => {
    let last = -1n;
    let on = true;
    refresh();
    const t = setInterval(async () => {
      try {
        const n = await client.getBlockNumber();
        if (on && last !== -1n && n !== last) await refresh();
        last = n;
      } catch {
        if (on) setStale(inPage ? "The test chain in this page stopped answering. Reload to start it again." : "The local chain stopped answering.");
      }
    }, 1500);
    return () => {
      on = false;
      clearInterval(t);
    };
  }, [refresh]);

  if (problem)
    return shell(
      <div className="notice">
        <h1>{inPage ? "The test chain didn't start." : "There's no local Canary to talk to yet."}</h1>
        <p>
          {inPage ? (
            <>Reload the page to start it again. The sandbox needs a browser that can run web workers.</>
          ) : (
            <>
              Start it with <code>app/local.sh</code>, then reload.
            </>
          )}{" "}
          The <a href="/">front page</a> works without it.
        </p>
      </div>,
    );
  if (!d || !data)
    return shell(
      <div className="notice">
        <p>{stale || "Reading the chain…"}</p>
      </div>,
    );
  return (
    <Ctx.Provider value={{ d, account, choose, accountError, ...data, stale, refresh }}>{shell(children)}</Ctx.Provider>
  );
}

export const maybeApp = () => useContext(Ctx);
