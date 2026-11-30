export const money = (n: number, digits = 0) =>
  "$" + n.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits });

export const signedMoney = (n: number, digits = 2) =>
  (Math.abs(n) < 0.005 ? "" : n > 0 ? "+" : "−") + money(Math.abs(n), digits);

export const pct = (fraction: number, digits = 2) => {
  const v = fraction * 100;
  const flat = Math.abs(v) < 0.5 * 10 ** -digits;
  return (flat ? "" : v > 0 ? "+" : "−") + Math.abs(v).toFixed(digits) + "%";
};

// hourly scores are often tiny. tiny is not zero, so it doesnt get to look like it
export const score = (x: number) => {
  if (x === 0) return "0%";
  if (Math.abs(x) * 100 < 0.0001) return (x > 0 ? "+" : "−") + "<0.0001%";
  return pct(x, 4);
};

// recorded block times, shown in UTC so everybody sees the same clock
export const clock = (t: number) => new Date(t * 1000).toISOString().slice(11, 16);
// round hours between two moments, so axes read 12:00 and not 11:59
export const hourTicks = (from: number, to: number, hours = 6) => {
  const step = hours * 3600;
  const out = [];
  for (let t = Math.ceil(from / step) * step; t <= to; t += step) out.push(t);
  return out;
};

export const date = (t: number) =>
  new Date(t * 1000).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric", timeZone: "UTC" });

export const REASONS: Record<string, string> = {
  PoolAway: "skipped: pool price too far from the outside price feed",
  OverCap: "refused: it would put more in the pool than allowed",
  Leaked: "refused: the move would lose more than the limit",
  RunLossLimit: "refused: the fund had lost enough to runs for one day",
  Deviation: "refused: pool price too far from the feed",
  Overspent: "refused: it tried to spend money it doesn't have",
  Other: "failed",
};
