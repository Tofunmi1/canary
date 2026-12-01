import { Component, StrictMode, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { injected, type Who } from "./chain/core";
import { short } from "./chain/math";
import { Landing } from "./landing/Landing";
import { Live, maybeApp } from "./live/app";
import { NewStrategy } from "./pages/NewStrategy";
import { StrategyPage } from "./pages/Strategy";
import { Story } from "./story/Story";
import { usePath } from "./router";
import "@fontsource-variable/archivo/standard.css";
import "./styles.css";
import "./live.css";

// three pages so far: the landing page at /, the story at /try, one strategy at /strategy/:id
function Account() {
  const app = maybeApp();
  if (!app) return null;
  const { account, choose, accountError } = app;
  return (
    <span className="account">
      <label>
        <span className="sr">Account</span>
        <select value={account.who} onChange={(e) => choose(e.target.value as Who)}>
          <option value="newcomer">Test account: new user</option>
          <option value="depositor">Test account: first depositor</option>
          <option value="curator">Test account: strategy manager</option>
          {injected() && <option value="wallet">Browser wallet</option>}
          <option value="none">Not connected</option>
        </select>
      </label>
      {account.address && <small>{short(account.address)}</small>}
      {accountError && <small className="bad">{accountError}</small>}
    </span>
  );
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
        <span className="side">
          <Account />
        </span>
      </nav>
      {children}
      <p className="foot">Local test chain, test money.</p>
    </>
  );
}

function Root() {
  const path = usePath().replace(/(.)\/$/, "$1");

  // the front door works with no chain at all
  if (path === "/") return <Landing />;

  const strategy = /^\/strategy\/(\d+)$/.exec(path);
  const flow = /^\/manage\/new(?:\/(\d+))?$/.exec(path);
  const page = strategy ? (
    <StrategyPage key={strategy[1]} id={Number(strategy[1])} />
  ) : flow ? (
    <NewStrategy key={flow[1] ?? "new"} id={flow[1] ? Number(flow[1]) : null} />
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
