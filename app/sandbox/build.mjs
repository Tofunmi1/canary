// builds the in-browser chain's starting points. run it after the contracts or the setup change:
//
//   npm run sandbox                  replay sandbox/transcript.json
//   npm run sandbox -- <rpc url>     first record a fresh transcript from a running local chain (app/local.sh chain), then replay it
//
// the transcript is every transaction sent to the test chain, with the block time it was mined at. replaying it on tevm gives the
// same addresses and the same state as the real thing. we save the state and the event logs as files, so the page starts in about
// a second instead of replaying every transaction (about 40 s) on each load.
//
// two starting points come out of it:
//   sandbox-*.json         everything in the transcript: the setup plus the strategies run on top of it, so the page opens with
//                          all of them live and you can trade and check them together (the default)
//   sandbox-empty-*.json   just the setup (deployment, funding, 24 market steps): one deposit and no strategies, to show adding one
import { createMemoryClient } from "tevm";
import { createPublicClient, http } from "viem";
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, "..", "public", "data");
const file = join(here, "transcript.json");

// 1. optionally record from a live chain
const url = process.argv[2];
if (url) {
  const pc = createPublicClient({ transport: http(url) });
  const head = Number(await pc.getBlockNumber());
  const rec = [];
  for (let n = 1; n <= head; n++) {
    const b = await pc.getBlock({ blockNumber: BigInt(n), includeTransactions: true });
    rec.push({
      n,
      ts: Number(b.timestamp),
      dt: n === 1 ? 0 : Number(b.timestamp) - Number(rec[n - 2].ts),
      txs: b.transactions.map((t) => ({
        from: t.from.toLowerCase(),
        to: t.to ? t.to.toLowerCase() : null,
        input: t.input,
        value: "0x" + t.value.toString(16),
        gas: "0x" + t.gas.toString(16),
      })),
    });
  }
  writeFileSync(file, JSON.stringify(rec));
  console.log("recorded", head, "blocks from", url);
}

const dep = JSON.parse(readFileSync(join(out, "local.json"), "utf8"));
const all = JSON.parse(readFileSync(file, "utf8"));
const CREATE2 = "0x4e59b44847b379578588920ca78fbf26c0b4956c";
// the deterministic deployer anvil has built in. the hook is deployed through it so its address carries its permission bits
const CREATE2_CODE =
  "0x7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";

// the setup ends at the 24th market step local.sh plays. anything after it is somebody using the chain
const SETUP_STEPS = 24;
let steps = 0;
const cut = all.findIndex((b) => b.txs.some((t) => t.to === dep.market.toLowerCase()) && ++steps === SETUP_STEPS);
if (cut < 0) throw new Error(`the transcript has fewer than ${SETUP_STEPS} market steps`);

async function build(T, prefix) {
  const c = createMemoryClient();
  const rpc = (method, params = []) => c.request({ method, params });
  await rpc("anvil_setCode", [CREATE2, CREATE2_CODE]);
  const accounts = [...new Set(T.flatMap((b) => b.txs.map((t) => t.from)))];
  for (const a of accounts) {
    await rpc("anvil_setBalance", [a, "0x" + (10n ** 24n).toString(16)]);
    await rpc("anvil_impersonateAccount", [a]);
  }
  const t0 = Date.now();
  for (const b of T) {
    for (const t of b.txs) {
      await rpc("evm_setNextBlockTimestamp", ["0x" + b.ts.toString(16)]);
      // sending mines its own block, so no evm_mine here (an extra one would jump the clock to the wall time)
      const hash = await rpc("eth_sendTransaction", [{ from: t.from, to: t.to ?? undefined, data: t.input, value: t.value, gas: t.gas }]);
      const r = await rpc("eth_getTransactionReceipt", [hash]);
      if (r?.status !== "0x1") throw new Error(`block ${b.n} failed (to ${t.to})`);
    }
  }
  for (const k of ["manager", "hook", "market", "token0", "token1", "feed", "router"]) {
    const code = await rpc("eth_getCode", [dep[k], "latest"]);
    if (!code || code === "0x") throw new Error(`${k} is not at ${dep[k]}: the transcript does not match local.json`);
  }
  const head = parseInt(await rpc("eth_blockNumber"), 16);
  const last = await rpc("eth_getBlockByNumber", ["latest", false]);
  const dump = await c.tevmDumpState();
  writeFileSync(join(out, `${prefix}-state.json`), JSON.stringify({ base: { number: head, timestamp: parseInt(last.timestamp, 16) }, accounts, state: dump.state }));
  const logs = await rpc("eth_getLogs", [{ fromBlock: "0x0", toBlock: "latest" }]);
  const blocks = {};
  for (const l of logs) {
    const n = parseInt(l.blockNumber, 16);
    if (blocks[n] === undefined) blocks[n] = parseInt((await rpc("eth_getBlockByNumber", [l.blockNumber, false])).timestamp, 16);
  }
  writeFileSync(join(out, `${prefix}-history.json`), JSON.stringify({ base: head, logs, blocks }));
  console.log(prefix.padEnd(16), `${T.length} blocks in ${((Date.now() - t0) / 1000).toFixed(1)} s | block ${head} | ${logs.length} logs`);
}

await build(all, "sandbox");
await build(all.slice(0, cut + 1), "sandbox-empty");
process.exit(0);
