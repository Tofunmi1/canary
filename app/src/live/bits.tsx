// small things more than one page says the same way
import { useApp } from "./app";

export const share = (x: number) => (x > 0 && x < 0.00005 ? "under 0.01%" : (x * 100).toFixed(2) + "%");
export const ago = (seconds: number) =>
  seconds < 90 ? "just now" : seconds < 5400 ? `${Math.round(seconds / 60)} min ago` : `${Math.round(seconds / 3600)} h ago`;
export const tokens = (n: number, symbol: "tETH" | "tUSDC") =>
  `${n.toLocaleString("en-US", { maximumFractionDigits: symbol === "tETH" ? 4 : 2 })} ${symbol}`;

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
