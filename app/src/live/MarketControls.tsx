// LOCAL CHAIN ONLY, lives under /house: nobody else is trading here, so these buttons are the market and the clock
import { useState } from "react";
import { why } from "../chain/words";
import { useApp } from "./app";
import { MARKETS, playMarket } from "./market";
import { Select } from "../ui/Select";

export function MarketControls() {
  const { d, snap, refresh } = useApp();
  const [kind, setKind] = useState<keyof typeof MARKETS>("calm");
  const [act, setAct] = useState(true);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");

  const hour = async () => {
    setError("");
    try {
      await playMarket(d, snap.live, kind, act, 12, (i) => setBusy(`Market moving… ${(i + 1) * 5} of 60 min`));
      await refresh();
    } catch (e) {
      setError(why(e));
    }
    setBusy("");
  };

  return (
    <div className="strip">
      <span>tETH is ${snap.price.toLocaleString("en-US", { maximumFractionDigits: 0 })} now</span>
      <label>
        Market
        <Select
          value={kind}
          onChange={(k) => setKind(k as keyof typeof MARKETS)}
          options={Object.entries(MARKETS).map(([k, v]) => ({ value: k, label: v.name }))}
        />
      </label>
      <label>
        <input type="checkbox" checked={act} onChange={(e) => setAct(e.target.checked)} />A test runner asks strategies
        to act
      </label>
      <button onClick={hour} disabled={!!busy}>
        {busy || "Move the market 1 hour"}
      </button>
      {error && <span className="bad">{error}</span>}
    </div>
  );
}
