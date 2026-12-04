import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// tevm, the EVM that runs the in-page chain, imports Node's "buffer". in a browser that is an empty stand-in, so point it at the
// real polyfill. the worker that hosts it needs the same
const nodeBuffer = [{ find: /^(node:)?buffer$/, replacement: "buffer/" }];

// PAGES=/canary/ builds for GitHub Pages, which serves a project under its repository name. unset, the site is at the root
export default defineConfig({
  base: process.env.PAGES || "/",
  plugins: [react()],
  resolve: { alias: nodeBuffer },
  worker: { format: "es" },
});
