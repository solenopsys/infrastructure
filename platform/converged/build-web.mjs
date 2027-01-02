#!/usr/bin/env bun
// Build shared Converged web runtime bundles into `platform/converged/dist/`:
// - converged-core.wasm        (WASM Effector, Zuno CSS, NRPC Cap'n Proto)
// - converged-core.js (+ .map) (shared `@converged/core` ESM module)
// - converged-ui.js   (+ .map) (shared `@converged/ui` ESM module, external `@converged/core`)
import { copyFileSync, mkdirSync } from "node:fs";
import { dirname, resolve } from "node:path";

const HERE = dirname(new URL(import.meta.url).pathname);
const ROOT = resolve(HERE, "../..");
const OUT_DIR = resolve(HERE, "dist");
const Z_CLI = resolve(ROOT, "lang/Z/z");
const BUILDER = resolve(ROOT, "lang/transplit/bun-z-build.mjs");

function run(cmd) {
  const proc = Bun.spawnSync(cmd, { cwd: ROOT, stdout: "inherit", stderr: "inherit" });
  if (proc.exitCode !== 0) {
    throw new Error(`Command failed (${proc.exitCode}): ${cmd.join(" ")}`);
  }
}

mkdirSync(OUT_DIR, { recursive: true });

// 1. Build shared WASM core
run([Z_CLI, "build", "platform/converged/core/wasm"]);
copyFileSync(
  resolve(HERE, "core/wasm/out/converged-core.wasm"),
  resolve(OUT_DIR, "converged-core.wasm"),
);

// 2. Build shared `@converged/core` ESM + source map
run([
  "bun",
  BUILDER,
  resolve(HERE, "core/src/index.sz"),
  "--outdir",
  OUT_DIR,
  "--naming",
  "converged-core.[ext]",
  "--target",
  "browser",
  "--minify",
  "--sourcemap=linked",
]);

// 3. Build shared `@converged/ui` ESM + source map (externalizing `@converged/core` so WASM core is a single instance!)
run([
  "bun",
  BUILDER,
  resolve(HERE, "ui/src/index.sz"),
  "--outdir",
  OUT_DIR,
  "--naming",
  "converged-ui.[ext]",
  "--external",
  "@converged/core",
  "--target",
  "browser",
  "--minify",
  "--sourcemap=linked",
]);
