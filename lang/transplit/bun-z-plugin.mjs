// Bun preload & bundler plugin for Script Z (.sz) and UI Script Z (.xz)
// Uses our self-hosted transplit-z compiler.
import { existsSync } from "node:fs";
import { dirname, resolve } from "node:path";

const HERE = dirname(new URL(import.meta.url).pathname);
const TRANSPLIT_CANDIDATES = [
  process.env.ZTRANSPLIT,
  resolve(HERE, "../Z/.zig-cache/host/transplit-z"),
  resolve(HERE, "zig-out/bin/transplit-z"),
].filter(Boolean);

const TRANSPLIT = TRANSPLIT_CANDIDATES.find((p) => existsSync(p));
if (!TRANSPLIT) {
  throw new Error("transplit-z binary not found; run lang/Z/z first");
}

export const zPlugin = {
  name: "z-transplit",
  setup(build) {
    build.onResolve({ filter: /^\.\.?\// }, (args) => {
      if (/\.(sz|xz|js|mjs|cjs|ts|tsx|json|css|wasm)$/.test(args.path)) return;
      const base = resolve(args.resolveDir, args.path);
      for (const ext of [".sz", ".xz", "/index.sz", "/index.xz"]) {
        if (existsSync(base + ext)) {
          return { path: base + ext };
        }
      }
    });
    build.onLoad({ filter: /\.(sz|xz)$/ }, (args) => {
      const mode = args.path.endsWith(".xz") ? "--xz" : "--sz";
      const proc = Bun.spawnSync([
        TRANSPLIT,
        mode,
        "--browser",
        "--exports",
        "--jsx-factory=React.createElement",
        args.path,
      ]);
      if (proc.exitCode !== 0) {
        throw new Error(`transplit-z failed on ${args.path}:\n${proc.stderr.toString()}`);
      }
      return {
        contents: proc.stdout.toString(),
        loader: "js",
      };
    });
  },
};

// When loaded via `bun --preload ...`, register the runtime plugin automatically.
if (typeof Bun !== "undefined" && typeof Bun.plugin === "function") {
  Bun.plugin(zPlugin);
}
