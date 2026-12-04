// checks the in-page chain from Node, the same way the app uses it: a viem client on top of the engine.
//   node sandbox/test.mjs
import { createPublicClient, createWalletClient, custom, decodeErrorResult } from "viem";
import { readFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { createEngine } from "../src/sandbox/engine.ts";
import { hookAbi, marketAbi } from "../src/chain/abi.ts";

const data = join(dirname(fileURLToPath(import.meta.url)), "..", "public", "data");
const d = JSON.parse(readFileSync(join(data, "local.json"), "utf8"));
let t = Date.now();
const start = process.argv[2] === "empty" ? "sandbox-empty" : "sandbox";
const engine = await createEngine(async (f) => JSON.parse(readFileSync(join(data, f), "utf8")), start);
console.log("boot", Date.now() - t, "ms");
const transport = custom({ request: ({ method, params }) => engine.request(method, params) });
const chain = { id: 31337, name: "x", nativeCurrency: { name: "E", symbol: "E", decimals: 18 }, rpcUrls: { default: { http: ["x"] } } };
const client = createPublicClient({ chain, transport, cacheTime: 0 });
let fails = 0;
const ok = (name, cond, extra = "") => {
  console.log(cond ? "ok  " : "FAIL", name, extra);
  if (!cond) fails++;
};

const base = JSON.parse(readFileSync(join(data, `${start}-history.json`), "utf8")).base;
ok("head is the setup's last block", (await client.getBlockNumber()) === BigInt(base), String(await client.getBlockNumber()));
ok("hook has code", (await client.getCode({ address: d.hook }))?.length > 1000);
const logs = await client.getLogs({ address: [d.hook, d.manager, d.router, d.market], fromBlock: 0n, toBlock: BigInt(base) });
ok("setup events are readable", logs.length > 50, logs.length + " logs");
const b5 = await client.getBlock({ blockNumber: logs[0].blockNumber });
ok("block times are the setup's", Number(b5.timestamp) > 1796220000 && Number(b5.timestamp) < 1796384000, String(b5.timestamp));

const due = await client.readContract({ address: d.hook, abi: hookAbi, functionName: "pokeDue" });
console.log("pokeDue", due, "| live sleeves", await client.readContract({ address: d.hook, abi: hookAbi, functionName: "liveSleeves" }).catch((e) => "n/a " + e.shortMessage), "| bookCount", await client.readContract({ address: d.hook, abi: hookAbi, functionName: "bookCount" }));

// no time asked for: the next block is one second on, not the wall clock days later
{
  const h = await client.getBlock();
  const hash = await createWalletClient({ chain, transport }).sendTransaction({ account: d.depositor, to: d.depositor, value: 1n, chain });
  const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 50 });
  const b = await client.getBlock({ blockNumber: r.blockNumber });
  ok("with no time asked, a block is one second after the last", b.timestamp - h.timestamp === 1n, String(b.timestamp - h.timestamp));
}

// a market step, the way the page does it: move the clock, then the depositor's account sends it
const wallet = createWalletClient({ chain, transport });
const before = await client.getBlock();
for (let i = 0; i < 3; i++) {
  await engine.request("evm_increaseTime", [300]);
  t = Date.now();
  const hash = await wallet.writeContract({
    address: d.market, abi: marketAbi, functionName: "step",
    args: [i % 2 ? -6 : 9, 3n, 40n * 10n ** 18n, [], [], false, d.hook], gas: 28_000_000n,
    account: d.depositor, chain,
  });
  const r = await client.waitForTransactionReceipt({ hash, pollingInterval: 50 });
  console.log("  step", i, r.status, Number(r.gasUsed), "gas", Date.now() - t, "ms");
  ok("step " + i + " succeeded", r.status === "success");
}
const after = await client.getBlock();
ok("time moved by the three steps", Number(after.timestamp - before.timestamp) >= 900, String(after.timestamp - before.timestamp) + " s");
const newLogs = await client.getLogs({ address: d.manager, fromBlock: BigInt(base + 1), toBlock: after.number });
ok("new events appear after the saved ones", newLogs.length > 0, newLogs.length + " logs");
const all = await client.getLogs({ address: [d.hook, d.manager, d.router, d.market], fromBlock: 0n, toBlock: after.number });
ok("old and new merge in one query", all.length > logs.length, `${logs.length} -> ${all.length}`);

// a call that must revert, and a revert we can read
try {
  await client.simulateContract({ address: d.hook, abi: hookAbi, functionName: "openSleeve", args: [0, d.adaptive, 1n, 1n], account: d.curator });
  ok("a refused call is refused", false);
} catch (e) {
  const msg = String(e.shortMessage ?? e.message).split("\n")[0];
  const inner = e.walk?.((x) => x.data !== undefined || x.errorName !== undefined);
  console.log("   revert detail:", inner?.errorName, inner?.data?.errorName, typeof inner?.data === "string" ? inner.data.slice(0, 20) : "");
  ok("a refused call is refused, with a reason", /revert|BondTooSmall|NoMargin|reverted/i.test(msg), msg);
}
console.log(fails ? `${fails} FAILED` : "all passed");
process.exit(fails ? 1 : 0);
