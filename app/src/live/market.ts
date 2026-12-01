// LOCAL CHAIN ONLY: nobody else is trading here, so this is the traders, the price feed and the clock
import { marketAbi } from "../chain/abi";
import { client, rpc, send, type Account, type Deployment } from "../chain/core";
import type { Strategy } from "../chain/state";

export const MARKETS = {
  calm: { name: "Calm", drift: 0, noise: 14 },
  up: { name: "tETH rising", drift: 22, noise: 12 },
  down: { name: "tETH falling", drift: -22, noise: 12 },
  jump: { name: "Sudden jump", drift: 0, noise: 10 },
};
export type MarketKind = keyof typeof MARKETS;

// five minutes of trading a step. `act` also has a stand-in runner ask each strategy to act
export async function playMarket(
  d: Deployment,
  live: Strategy[],
  kind: MarketKind,
  act: boolean,
  steps: number,
  onStep?: (done: number) => void,
) {
  // the local chain signs for this one whoever you are connected as
  const runner: Account = { who: "depositor", address: d.depositor };
  const known = live.filter((s) => s.step !== "setup" && s.kind !== "other");
  const m = MARKETS[kind];
  for (let i = 0; i < steps; i++) {
    onStep?.(i);
    await rpc("evm_increaseTime", [300]);
    const jump = kind === "jump" && i === Math.floor(steps / 2) ? (Math.random() < 0.5 ? -450 : 450) : 0;
    const move = Math.round(m.drift + (Math.random() * 2 - 1) * m.noise) + jump;
    const hash = await send(runner, {
      address: d.market,
      abi: marketAbi,
      functionName: "step",
      args: [move, 3n, 40n * 10n ** 18n, known.map((s) => s.id), known.map((s) => s.code), act, d.hook],
      // an estimate would leave the runs inside too little gas, and they fail quietly
      gas: 28_000_000n,
    });
    const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 100 });
    if (r.status !== "success") throw new Error("The test market's step failed.");
  }
}
