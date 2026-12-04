// small things more than one page says the same way
import { inPage } from "../chain/core";
import { restartSandbox, startsEmpty } from "../sandbox/provider";
import { useApp } from "./app";

export const share = (x: number) => (x > 0 && x < 0.00005 ? "under 0.01%" : (x * 100).toFixed(2) + "%");
export const ago = (seconds: number) =>
  seconds < 90 ? "just now" : seconds < 5400 ? `${Math.round(seconds / 60)} min ago` : `${Math.round(seconds / 3600)} h ago`;
export const tokens = (n: number, symbol: "tETH" | "tUSDC") =>
  `${n.toLocaleString("en-US", { maximumFractionDigits: symbol === "tETH" ? 4 : 2 })} ${symbol}`;

// what this chain is, said once and plainly on the pages people test on
export function SandboxNote() {
  if (!inPage)
    return (
      <p className="sandbox-note">
        <b>Local test chain.</b> Test money and a made-up market. Everything here runs on the node this page is pointed at.
      </p>
    );
  const empty = startsEmpty();
  return (
    <p className="sandbox-note">
      <b>This is a sandbox.</b> The chain runs inside your browser tab: the real Canary contracts, fake money and a made-up market.
      Nothing is saved or sent anywhere, so break whatever you like.{" "}
      <button className="linklike" onClick={() => restartSandbox(empty)}>
        Reset
      </button>{" "}
      puts it back, or{" "}
      <button className="linklike" onClick={() => restartSandbox(!empty)}>
        {empty ? "start with five strategies running" : "start with none"}
      </button>
      .
    </p>
  );
}

export function Banner() {
  const { snap, stale } = useApp();
  return (
    <>
      {snap.mode === 1 && (
        <p className="banner">
          <b>Price protection is on.</b> You can still deposit and withdraw. Strategies can't be opened, funded or run.
          A check can lower records but not raise them.
        </p>
      )}
      {snap.mode === 2 && (
        <p className="banner">
          <b>The price feed is unusable.</b> Nothing is scored. You can still withdraw.
        </p>
      )}
      {stale && (
        <p className="banner">
          <b>What's on screen may be old.</b> {stale}
        </p>
      )}
    </>
  );
}
