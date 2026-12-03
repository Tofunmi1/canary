import { useEffect, useState } from "react";
import { readPool, type Pool } from "../chain/trade";
import { useApp } from "../live/app";

// the pool right now, read again whenever the chain moves
export function usePool() {
  const { d, snap } = useApp();
  const [pool, setPool] = useState<Pool | null>(null);
  useEffect(() => {
    let on = true;
    readPool(d).then((p) => on && setPool(p), () => {});
    return () => {
      on = false;
    };
  }, [snap.block]);
  return pool;
}

// a window of prices that shows the recent past and whatever else has to be on screen
export function windowFor(now: number, history: { price: number }[], extra: number[], least = 0.06) {
  const seen = [...history.slice(-400).map((p) => p.price), ...extra];
  const reach = Math.max(now * least, ...seen.map((p) => Math.abs(p - now) * 1.25));
  const half = Math.min(reach, now * 0.8);
  return { lo: now - half, hi: now + half };
}

// what somebody typed, kept to a plain decimal number
export const decimal = (s: string) => {
  const clean = s.replace(/,/g, "").replace(/[^0-9.]/g, "");
  const dot = clean.indexOf(".");
  return dot < 0 ? clean : clean.slice(0, dot + 1) + clean.slice(dot + 1).replace(/\./g, "").slice(0, 18);
};

// a number small enough to type with: six significant places, never in e notation
export const typed = (n: number) =>
  n === 0 ? "" : n.toLocaleString("en-US", { maximumSignificantDigits: 6, useGrouping: false });
