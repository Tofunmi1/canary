// makes the default starting point: the setup alone (sandbox-empty), then five different strategies opened the way the test page
// opens them, an hour of market and a check to start their records. the result is saved as sandbox-state.json and
// sandbox-history.json, so the page opens with five strategies at 1.00% each, ready to test.
//
//   npm run seed          (after `npm run sandbox`, which builds the empty start it begins from)
import { createPublicClient, createWalletClient, custom, decodeAbiParameters, parseEventLogs } from "viem";
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { createEngine } from "../src/sandbox/engine.ts";
import { adaptiveAbi, bandAbi, genericAbi, hookAbi, marketAbi, tokenAbi } from "../src/chain/abi.ts";

const data = join(dirname(fileURLToPath(import.meta.url)), "..", "public", "data");
const d = JSON.parse(readFileSync(join(data, "local.json"), "utf8"));
const engine = await createEngine(async (f) => JSON.parse(readFileSync(join(data, f), "utf8")), "sandbox-empty");
const transport = custom({ request: ({ method, params }) => engine.request(method, params) });
const chain = { id: 31337, name: "x", nativeCurrency: { name: "E", symbol: "E", decimals: 18 }, rpcUrls: { default: { http: ["x"] } } };
const client = createPublicClient({ chain, transport, cacheTime: 0 });
const wallet = createWalletClient({ chain, transport });
const hook = { address: d.hook, abi: hookAbi };

const out = (abi, name) => abi.find((x) => x.type === "function" && x.name === name).outputs;
const cfg = {
  adaptive: decodeAbiParameters(out(adaptiveAbi, "config"), d.adaptiveDefaults)[0],
  band: decodeAbiParameters(out(bandAbi, "config"), d.bandDefaults)[0],
  general: (i) => decodeAbiParameters(out(genericAbi, "config"), d.presets[i])[0],
};
// five that behave differently. names match the page's picker
const PICKS = [
  { name: "Fixed range", code: d.generic, configure: (id) => ({ address: d.generic, abi: genericAbi, functionName: "configure", args: [id, cfg.general(0)] }) },
  { name: "Recentre", code: d.generic, configure: (id) => ({ address: d.generic, abi: genericAbi, functionName: "configure", args: [id, cfg.general(1)] }) },
  { name: "Width follows swings", code: d.generic, configure: (id) => ({ address: d.generic, abi: genericAbi, functionName: "configure", args: [id, cfg.general(2)] }) },
  { name: "Adaptive", code: d.adaptive, configure: (id) => ({ address: d.adaptive, abi: adaptiveAbi, functionName: "configure", args: [id, cfg.adaptive] }) },
  { name: "Held band", code: d.band, configure: (id) => ({ address: d.band, abi: bandAbi, functionName: "configure", args: [id, cfg.band] }) },
];

const send = async (account, call, gas = 12_000_000n) => {
  const hash = await wallet.writeContract({ ...call, account, chain, gas });
  const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 20 });
  if (r.status !== "success") throw new Error(`${call.functionName} failed`);
  return r;
};

const me = d.curator;
const minBond = BigInt(d.minBond);
await send(me, { address: d.token1, abi: tokenAbi, functionName: "approve", args: [d.hook, minBond * 10n] });
for (const p of PICKS) {
  const nav = await client.readContract({ ...hook, functionName: "bookNav", args: [0] });
  const amount = (((nav * BigInt(d.w0)) / 10n ** 18n) * 995n) / 1000n;
  const r = await send(me, { ...hook, functionName: "openSleeve", args: [0, p.code, amount, minBond] });
  const id = Number(parseEventLogs({ abi: hookAbi, logs: r.logs, eventName: "SleeveOpened" })[0].args.id);
  await send(me, p.configure(id));
  await send(me, { ...hook, functionName: "run", args: [id, "0x"] });
  console.log("opened", id, p.name);
}

// the market, the way the test page plays it: five minutes a step, twelve steps an hour, the strategies asked to act
const MOVES = {
  calm: (i) => [6, 9, -4, 12, 3, -8, -11, -5, 7, 14, 10, -3][i % 12],
};
async function hour(kind) {
  const ids = await client.readContract({ ...hook, functionName: "liveSleeves" });
  const codes = await Promise.all(ids.map(async (id) => (await client.readContract({ ...hook, functionName: "getSleeve", args: [id] })).strategy));
  for (let i = 0; i < 12; i++) {
    await engine.request("evm_increaseTime", [300]);
    await send(d.depositor, { address: d.market, abi: marketAbi, functionName: "step", args: [MOVES[kind](i), 3n, 40n * 10n ** 18n, ids, codes, true, d.hook] }, 28_000_000n);
  }
}
const check = () => send(d.depositor, { ...hook, functionName: "poke", args: [] });
const report = async (label) => {
  const ids = await client.readContract({ ...hook, functionName: "liveSleeves" });
  const rows = [];
  for (const id of ids) rows.push(`${id}:${(Number((await client.readContract({ ...hook, functionName: "getSleeve", args: [id] })).W) / 1e18).toFixed(3)}`);
  console.log(label.padEnd(24), "W", rows.join("  "));
};

// one calm hour so the charts have something to show, then the first check, which only starts each record. every strategy is
// still at its 1.00% start: the first test hour is what separates them
await hour("calm");
await check();
await report("records started");

const { state, history } = await engine.dump();
writeFileSync(join(data, "sandbox-state.json"), JSON.stringify(state));
writeFileSync(join(data, "sandbox-history.json"), JSON.stringify(history));
console.log("saved: block", state.base.number, "|", history.logs.length, "logs");
process.exit(0);
