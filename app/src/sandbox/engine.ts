// the chain that lives in the page. an EVM (tevm) started from a saved copy of the setup, so there is nothing to install
// or run: the hook, the pool, the market and the test accounts are already there at the same addresses as on a local chain.
//
// it speaks the same JSON-RPC the app sends to a local node, with three differences:
//   1. the saved state has no blocks, so empty ones are mined up to where the setup ended. block numbers carry on from there.
//   2. those empty blocks are stamped with the times the setup really happened at (for the history), not the saved ones.
//   3. the setup's events can't be read back from empty blocks, so eth_getLogs adds them from the saved history file.
// plain TypeScript with no browser calls, so Node can load it too (that is how it is tested)
import { createMemoryClient } from "tevm";

export type Json = Record<string, unknown>;
type Log = { address: string; blockNumber: string; topics: string[] } & Json;
type Saved = { base: { number: number; timestamp: number }; accounts: string[]; state: Json };
type History = { base: number; logs: Log[]; blocks: Record<string, number> };

export type Engine = {
  request(method: string, params?: unknown[]): Promise<unknown>;
  // the chain as it is now, in the same shape the starting-point files have (sandbox/seed.mjs saves it as the default start)
  dump(): Promise<{ state: Json; history: Json }>;
};

const toHex = (n: number | bigint) => "0x" + n.toString(16);
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

// `from` picks the starting point: "sandbox" is the setup with its strategies already live, "sandbox-empty" is the setup alone
export async function createEngine(load: (file: string) => Promise<unknown>, from = "sandbox"): Promise<Engine> {
  const [saved, hist] = (await Promise.all([load(`${from}-state.json`), load(`${from}-history.json`)])) as [Saved, History];
  const c = createMemoryClient();
  const rpc = (method: string, params: unknown[] = []) => (c as unknown as { request(a: Json): Promise<unknown> }).request({ method, params });

  await c.tevmLoadState({ state: saved.state as never });
  // empty blocks 1..base, the last one at the time the setup ended
  await rpc("evm_setNextBlockTimestamp", [toHex(saved.base.timestamp - (saved.base.number - 1))]);
  await c.tevmMine({ blockCount: saved.base.number, interval: 1 });
  // the test accounts sign for themselves: nobody holds a key
  for (const a of saved.accounts) await rpc("anvil_impersonateAccount", [a]);

  const head = async () => parseInt((await rpc("eth_blockNumber")) as string, 16);
  const num = async (tag: unknown) => (tag === undefined || tag === "latest" || tag === "pending" ? head() : tag === "earliest" ? 0 : parseInt(tag as string, 16));

  async function getLogs(f: Json): Promise<unknown[]> {
    const from = await num(f.fromBlock);
    const to = await num(f.toBlock);
    const want = f.address === undefined ? null : ([] as string[]).concat(f.address as string | string[]);
    const old = hist.logs.filter((l) => {
      const n = parseInt(l.blockNumber, 16);
      return n >= from && n <= to && (!want || want.some((a) => same(a, l.address)));
    });
    if (to <= hist.base) return old;
    // tevm takes one address at most, so ask for everything in the range and keep the addresses we were asked for
    const { address: _skip, ...rest } = f;
    const fresh = (await rpc("eth_getLogs", [{ ...rest, fromBlock: toHex(Math.max(from, hist.base + 1)), toBlock: toHex(to) }])) as Log[];
    return [...old, ...fresh.filter((l) => !want || want.some((a) => same(a, l.address)))];
  }

  // the clock belongs to the chain, not the wall. left alone, tevm stamps a new block with the real time, which is days after the
  // setup ended: the price feed would be stale and the fund in price protection before anyone did anything. so a block comes one
  // second after the one before, unless the page has asked for a later time (evm_increaseTime, evm_setNextBlockTimestamp)
  let asked = false;
  const MINES = ["eth_sendTransaction", "eth_sendRawTransaction", "evm_mine", "anvil_mine"];
  const SETS = ["evm_increaseTime", "evm_setNextBlockTimestamp", "anvil_setNextBlockTimestamp", "anvil_increaseTime"];

  const self: Engine = {
    async dump() {
      const n = await head();
      const last = (await self.request("eth_getBlockByNumber", ["latest", false])) as Json;
      const logs = (await getLogs({ fromBlock: "0x0", toBlock: "latest" })) as Log[];
      const blocks: Record<string, number> = {};
      for (const l of logs) {
        const k = parseInt(l.blockNumber, 16);
        if (blocks[k] === undefined) blocks[k] = parseInt(((await self.request("eth_getBlockByNumber", [l.blockNumber, false])) as Json).timestamp as string, 16);
      }
      const dump = await c.tevmDumpState();
      return {
        state: { base: { number: n, timestamp: parseInt(last.timestamp as string, 16) }, accounts: saved.accounts, state: dump.state as Json },
        history: { base: n, logs, blocks },
      };
    },
    async request(method, params = []) {
      if (SETS.includes(method)) asked = true;
      if (MINES.includes(method)) {
        if (!asked) {
          const last = (await rpc("eth_getBlockByNumber", ["latest", false])) as Json;
          await rpc("evm_setNextBlockTimestamp", [toHex(parseInt(last.timestamp as string, 16) + 1)]);
        }
        asked = false;
      }
      // the app is built for the local chain's id (31337), and tevm's own default is 900
      if (method === "eth_chainId") return toHex(31337);
      if (method === "net_version") return "31337";
      if (method === "eth_getLogs") return getLogs(params[0] as Json);
      if (method === "eth_getBlockByNumber") {
        const block = (await rpc(method, params)) as Json | null;
        const n = block && parseInt(block.number as string, 16);
        // the empty blocks carry the times the setup really had
        if (block && n && hist.blocks[n] !== undefined) return { ...block, timestamp: toHex(hist.blocks[n]) };
        return block;
      }
      return rpc(method, params);
    },
  };
  return self;
}
