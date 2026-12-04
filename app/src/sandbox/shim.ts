// tevm was written for Node. a worker has neither `process` nor `Buffer`, so give it small stand-ins before it loads.
// this has to be the first import of the worker: modules run in the order they are imported
import { Buffer } from "buffer";

const g = globalThis as unknown as Record<string, unknown>;
g.Buffer ??= Buffer;
g.process ??= {
  env: {},
  argv: [],
  version: "v20.0.0",
  versions: {},
  platform: "browser",
  browser: true,
  cwd: () => "/",
  nextTick: (fn: (...a: unknown[]) => void, ...a: unknown[]) => queueMicrotask(() => fn(...a)),
  emitWarning: () => {},
  on: () => {},
};
