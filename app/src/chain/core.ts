// the connection: which contracts, which account, how to send
import {
  createPublicClient,
  createWalletClient,
  custom,
  defineChain,
  http,
  type Abi,
  type Address,
  type Hex,
} from "viem";
import { sandbox } from "../sandbox/provider";

export type Deployment = {
  chainId: number;
  manager: Address;
  hook: Address;
  token0: Address;
  token1: Address;
  feed: Address;
  market: Address;
  adaptive: Address;
  generic: Address;
  band: Address;
  router: Address;
  positions: Address;
  batch: Address;
  runLossPerDay: string;
  marginMaxS2: string;
  marginBar: number;
  depositor: Address;
  curator: Address;
  newcomer: Address;
  w0: string;
  clip: string;
  minBond: string;
  feePhi: string;
  vestSecs: number;
  bondNotice: number;
  cooldown: number;
  backstop: number;
  spacing: number;
  presets: Hex[];
  adaptiveDefaults: Hex;
  bandDefaults: Hex;
};

export const RPC = "http://127.0.0.1:8545";

// the chain lives in the page by default: a copy of the setup, run by an EVM in a worker. nothing to start, nothing to
// install, and a reload puts it back to the first deposit. `?chain=anvil` points the app at a node on RPC instead (app/local.sh)
export const inPage = typeof location === "undefined" || new URLSearchParams(location.search).get("chain") !== "anvil";
const transport = inPage ? custom(sandbox) : http(RPC, { batch: true });

export const chain = defineChain({
  id: 31337,
  name: inPage ? "Test chain in your browser" : "Local test chain",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: [RPC] } },
});

export const client = createPublicClient({ chain, transport, cacheTime: 0 });

export async function loadDeployment(): Promise<Deployment> {
  const r = await fetch(import.meta.env.BASE_URL + "data/local.json", { cache: "no-store" });
  if (!r.ok || !r.headers.get("content-type")?.includes("json")) throw new Error("missing");
  const d: Deployment = await r.json();
  // a chain that was restarted has none of this
  const code = await client.getCode({ address: d.hook });
  if (!code) throw new Error("stale");
  return d;
}

// test accounts are the local chain's own unlocked accounts: it signs for them, no keys live in this app
export type Who = "newcomer" | "curator" | "depositor" | "wallet" | "none";

type Provider = { request(a: { method: string; params?: unknown[] }): Promise<unknown> };
export const injected = () => (window as unknown as { ethereum?: Provider }).ethereum;

export type Account = { who: Who; address: Address | null };

export async function connect(d: Deployment, who: Who): Promise<Account> {
  if (who === "none") return { who, address: null };
  if (who !== "wallet") return { who, address: d[who] };
  const p = injected();
  if (!p) throw new Error("No browser wallet found.");
  const [address] = (await p.request({ method: "eth_requestAccounts" })) as Address[];
  const id = Number(await p.request({ method: "eth_chainId" }));
  if (id !== chain.id)
    throw new Error(`Your wallet is on another network. Switch it to ${RPC} (chain ${chain.id}) and connect again.`);
  return { who, address };
}

export type Call = {
  address: Address;
  abi: Abi;
  functionName: string;
  args: readonly unknown[];
  gas?: bigint;
};

// throws exactly when the real thing would
export async function simulate(account: Account, call: Call) {
  return client.simulateContract({ ...call, account: account.address! });
}

export async function send(account: Account, call: Call): Promise<Hex> {
  const wallet = createWalletClient({
    chain,
    transport: account.who === "wallet" ? custom(injected()!) : transport,
  });
  return wallet.writeContract({ ...call, account: account.address!, chain });
}

export const rpc = (method: string, params: unknown[] = []) =>
  client.request({ method, params } as never) as Promise<unknown>;
