// the page's side of the in-page chain: an EIP-1193 provider that hands every request to the worker. viem takes it as a
// transport (custom(sandbox)), so the app reads and sends exactly as it would against a local node.
//
// nothing is saved. the chain starts from the same setup every time the page loads, so a reload is a reset
type Pending = { ok: (v: unknown) => void; fail: (e: unknown) => void };

let worker: Worker | null = null;
let next = 1;
const waiting = new Map<number, Pending>();

// rebuild an error from what the worker sent, so the app can still read its code, its revert data and what caused it
function rebuild(p: unknown): Error {
  const o = (p ?? {}) as Record<string, unknown>;
  const err = new Error(String(o.message ?? "the in-page chain failed")) as Error & Record<string, unknown>;
  for (const k of ["name", "shortMessage", "details", "code", "data", "docsPath"]) if (o[k] !== undefined) err[k] = o[k];
  if (o.cause) err.cause = rebuild(o.cause);
  return err;
}

function start(): Worker {
  if (worker) return worker;
  const w = new Worker(new URL("./worker.ts", import.meta.url), { type: "module" });
  w.onmessage = (e: MessageEvent) => {
    const { id, result, error } = e.data as { id: number; result?: unknown; error?: unknown };
    const p = waiting.get(id);
    if (!p) return;
    waiting.delete(id);
    if (error !== undefined) p.fail(rebuild(error));
    else p.ok(result);
  };
  // the worker boots by itself. its "ready" note (id -1) is not a reply to anything we asked
  w.onerror = (e) => {
    for (const p of waiting.values()) p.fail(new Error(e.message || "the in-page chain could not start"));
    waiting.clear();
  };
  worker = w;
  // which starting point: ?start=empty is the setup alone, anything else has the strategies already live
  w.postMessage({ id: 0, method: "init", start: new URLSearchParams(location.search).get("start") ?? "" });
  return w;
}

export const sandbox = {
  request({ method, params }: { method: string; params?: unknown }): Promise<unknown> {
    const w = start();
    return new Promise((ok, fail) => {
      const id = next++;
      waiting.set(id, { ok, fail });
      w.postMessage({ id, method, params: params ?? [] });
    });
  },
};

// back to the first deposit: throw the chain away. the next request starts a fresh one
export function resetSandbox() {
  worker?.terminate();
  worker = null;
  for (const p of waiting.values()) p.fail(new Error("the chain was reset"));
  waiting.clear();
}

// start over, on the default start (five strategies running) or on the empty one (?start=empty). a reload gives a fresh chain
export function restartSandbox(toEmpty: boolean) {
  resetSandbox();
  const q = new URLSearchParams(location.search);
  if (toEmpty) q.set("start", "empty");
  else q.delete("start");
  const s = q.toString();
  location.assign(location.pathname + (s ? "?" + s : "") + location.hash);
}

export const startsEmpty = () => new URLSearchParams(location.search).get("start") === "empty";
