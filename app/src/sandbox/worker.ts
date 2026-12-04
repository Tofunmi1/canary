// runs the in-page chain off the main thread. one heavy transaction (a market step, an hourly check) takes a second or two of
// JavaScript EVM time, and on the main thread that would freeze the page while it ran
import "./shim"; // first: it gives the EVM the Node globals it expects
import { createEngine, type Engine } from "./engine";

const ctx = self as unknown as { postMessage(m: unknown): void; onmessage: ((e: MessageEvent) => void) | null };

// the page's first message says which starting point to boot from. everything else waits for it
let begin: (from: string) => void;
const told = new Promise<string>((ok) => (begin = ok));
const booting: Promise<Engine> = told.then((from) =>
  createEngine(async (file) => {
    const r = await fetch(`${import.meta.env.BASE_URL}data/${file}`, { cache: "no-store" });
    if (!r.ok) throw new Error(`missing ${file}`);
    return r.json();
  }, from),
);

// an error has to cross as plain data. keep what the app reads: the code, the revert data, and the chain of causes
function plain(e: unknown, depth = 0): unknown {
  if (!e || typeof e !== "object" || depth > 5) return e === undefined ? undefined : { message: String(e) };
  const o = e as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const k of ["name", "message", "shortMessage", "details", "code", "docsPath"]) if (o[k] !== undefined) out[k] = o[k];
  if (o.data !== undefined) out.data = typeof o.data === "bigint" ? o.data.toString() : o.data;
  if (o.cause) out.cause = plain(o.cause, depth + 1);
  return out;
}

ctx.onmessage = async (e: MessageEvent) => {
  const { id, method, params, start } = e.data as { id: number; method: string; params?: unknown[]; start?: string };
  if (method === "init") return begin(start === "empty" ? "sandbox-empty" : "sandbox");
  try {
    const engine = await booting;
    ctx.postMessage({ id, result: await engine.request(method, params) });
  } catch (err) {
    ctx.postMessage({ id, error: plain(err) });
  }
};
// the first answer tells the page the chain is up
booting.then(
  () => ctx.postMessage({ id: -1, result: "ready" }),
  (err) => ctx.postMessage({ id: -1, error: plain(err) }),
);
