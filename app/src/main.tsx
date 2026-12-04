import { Component, StrictMode, useEffect, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { inPage, injected, type Who } from "./chain/core";
import { resetSandbox } from "./sandbox/provider";
import { short } from "./chain/math";
import { Landing } from "./landing/Landing";
import { Evidence } from "./landing/Evidence";
import { Replay } from "./landing/Replay";
import { Live, maybeApp } from "./live/app";
import { Earn } from "./pages/Earn";
import { House } from "./pages/House";
import { Manage } from "./pages/Manage";
import { NewStrategy } from "./pages/NewStrategy";
import { Portfolio } from "./pages/Portfolio";
import { Strategies } from "./pages/Strategies";
import { StrategyPage } from "./pages/Strategy";
import { Story } from "./story/Story";
import { usePath, withBase } from "./router";
import "@fontsource-variable/archivo/standard.css";
import "./styles.css";
import "./live.css";
import { Select } from "./ui/Select";

// three pages: the landing page at /, the story at /try, one strategy at /strategy/:id
function Account() {
  const app = maybeApp();
  if (!app) return null;
  const { account, choose, accountError } = app;
  return (
    <span className="account">
      <label>
        <span className="sr">Account</span>
        <Select
          label="Account"
          value={account.who}
          onChange={(w) => choose(w as Who)}
          options={[
            { value: "newcomer", label: "Test account: new user" },
            { value: "depositor", label: "Test account: first depositor" },
            { value: "curator", label: "Test account: strategy manager" },
            ...(injected() ? [{ value: "wallet", label: "Browser wallet" }] : []),
            { value: "none", label: "Not connected" },
          ]}
        />
      </label>
      {account.address && <small>{short(account.address)}</small>}
      {accountError && <small className="bad">{accountError}</small>}
    </span>
  );
}

// the story is the app. the places beside it, in a row
const MORE: [string, string, (p: string) => boolean][] = [
  ["/earn", "Earn", (p) => p.startsWith("/earn")],
  ["/portfolio", "Portfolio", (p) => p === "/portfolio"],
  ["/strategies", "Strategies", (p) => p.startsWith("/strateg")],
  ["/manage", "Manage", (p) => p.startsWith("/manage")],
];

function Links({ path }: { path: string }) {
  return (
    <>
      {MORE.map(([to, name, on]) => (
        <a key={to} href={to} aria-current={on(path) ? "page" : undefined}>
          {name}
        </a>
      ))}
    </>
  );
}

// the in-page chain starts from the strategies already running, or (?start=empty) from the setup alone. either way a fresh chain
const empty = new URLSearchParams(location.search).get("start") === "empty";
function restart(toEmpty: boolean) {
  resetSandbox();
  const q = new URLSearchParams(location.search);
  if (toEmpty) q.set("start", "empty");
  else q.delete("start");
  const s = q.toString();
  location.assign(location.pathname + (s ? "?" + s : "") + location.hash);
}

function Shell({ path, children }: { path: string; children: ReactNode }) {
  return (
    <>
      <nav className="top">
        <a className="wordmark" href="/">
          CANARY
        </a>
        <a href="/try" aria-current={path === "/try" ? "page" : undefined}>
          Story
        </a>
        <Links path={path} />
        <span className="side">
          <Account />
        </span>
      </nav>
      {children}
      <p className="foot">
        {inPage ? "A test chain running in your browser, with test money." : "Local test chain, test money."} Test controls are in{" "}
        <a href="/house">the house</a>.
        {inPage && (
          <>
            {" "}
            <button className="linklike" onClick={() => restart(empty)}>
              Reset the chain
            </button>
            {" · "}
            <button className="linklike" onClick={() => restart(!empty)}>
              {empty ? "Start with the strategies already running" : "Start with no strategies"}
            </button>
          </>
        )}
      </p>
    </>
  );
}

function Root() {
  const path = usePath().replace(/(.)\/$/, "$1");
  const oldLiquidity = path === "/earn/deposit" ? "fund" : path === "/earn/range" ? "range" : undefined;
  // every hook goes above the early return, or going from / to another page changes how many hooks render
  useEffect(() => {
    if (oldLiquidity) history.replaceState(null, "", withBase("/earn"));
  }, [oldLiquidity]);

  // the front door works with no chain at all
  if (path === "/") return <Landing />;
  if (path === "/evidence") return <Evidence />;
  if (path === "/replay") return <Replay />;

  const strategy = /^\/strategy\/(\d+)$/.exec(path);
  const flow = /^\/manage\/new(?:\/(\d+))?$/.exec(path);
  const page = strategy ? (
    <StrategyPage key={strategy[1]} id={Number(strategy[1])} />
  ) : flow ? (
    <NewStrategy key={flow[1] ?? "new"} id={flow[1] ? Number(flow[1]) : null} />
  ) : path === "/strategies" ? (
    <Strategies />
  ) : path === "/manage" ? (
    <Manage />
  ) : path === "/house" ? (
    <House />
  ) : path === "/earn" || oldLiquidity ? (
    <Earn key={path} initialMode={oldLiquidity} />
  ) : path === "/portfolio" ? (
    <Portfolio />
  ) : path === "/try" ? (
    <Story />
  ) : (
    <div className="notice">
      <h1>There's no page here.</h1>
      <p>
        <a href="/try">Go to the story</a>
      </p>
    </div>
  );
  return <Live shell={(body) => <Shell path={path}>{body}</Shell>}>{page}</Live>;
}

// a crash shows what broke instead of a blank page
class Crash extends Component<{ children: ReactNode }, { error: Error | null }> {
  state = { error: null as Error | null };
  static getDerivedStateFromError(error: Error) {
    return { error };
  }
  render() {
    if (!this.state.error) return this.props.children;
    return (
      <div className="notice">
        <h1>This page crashed.</h1>
        <p>Reload once. If it comes back, this is the error:</p>
        <pre style={{ whiteSpace: "pre-wrap" }}>{String(this.state.error.stack ?? this.state.error)}</pre>
      </div>
    );
  }
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <Crash>
      <Root />
    </Crash>
  </StrictMode>,
);
