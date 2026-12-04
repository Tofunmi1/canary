// the house: everything that exists only to try Canary out or show it off. none of it is part of the product
import { useState } from "react";
import { tokenAbi } from "../chain/abi";
import { client, send } from "../chain/core";
import { why } from "../chain/words";
import { useApp } from "../live/app";
import { tokens } from "../live/bits";
import { num } from "../chain/math";
import { MarketControls } from "../live/MarketControls";

export function House() {
  const { d, snap, account, refresh } = useApp();
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState("");

  const mint = async () => {
    setBusy(true);
    setNote("");
    try {
      for (const [address, amount] of [
        [d.token0, 5n],
        [d.token1, 10_000n],
      ] as const) {
        const hash = await send(account, {
          address,
          abi: tokenAbi,
          functionName: "mint",
          args: [account.address!, amount * 10n ** 18n],
        });
        await client.waitForTransactionReceipt({ hash, pollingInterval: 100 });
      }
      await refresh();
      setNote("Added 5 tETH and 10,000 tUSDC.");
    } catch (e) {
      setNote(why(e));
    }
    setBusy(false);
  };

  return (
    <>
      <header className="surface">
        <h1>The house: test controls and recorded days.</h1>
        <p className="money-line">Nothing on this page is part of Canary itself. The money and the trading are made up.</p>
        <div className="actions">
          <a className="button primary" href="/house/days">
            Watch recorded days
          </a>
        </div>
      </header>
      <main>
        <section className="band">
          <h2>Move the market</h2>
          <p>Nobody else trades on the local chain, so these buttons are the traders, the price feed and the clock.</p>
          <MarketControls />
        </section>
        <section className="band">
          <h2>Test tokens</h2>
          {account.address ? (
            <>
              <p>
                This account has {tokens(num(snap.myCash), "tUSDC")}. Tokens cost nothing and are worth nothing.
              </p>
              <button onClick={mint} disabled={busy}>
                {busy ? "Adding…" : "Get 5 tETH and 10,000 tUSDC"}
              </button>
            </>
          ) : (
            <p>Choose an account, top right.</p>
          )}
          {note && <p aria-live="polite">{note}</p>}
        </section>
        <section className="band">
          <h2>Test accounts</h2>
          <dl className="rows">
            <dt>New user</dt>
            <dd>Has tokens, nothing in the fund. Start here to try depositing.</dd>
            <dt>First depositor</dt>
            <dd>Started the fund, so owns nearly all of it.</dd>
            <dt>Strategy manager</dt>
            <dd>Has tUSDC for safety deposits.</dd>
          </dl>
          <p className="muted">
            The test chain signs for them. For a clean start, use "Reset the chain" at the bottom of the page, or reload.
          </p>
        </section>
      </main>
    </>
  );
}
