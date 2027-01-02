// Bun preload & bundler plugin for Script Z (.sz) and UI Script Z (.xz)
// Uses our self-hosted transplit-z compiler and resolves shared `@converged/*` aliases.
import { existsSync } from "node:fs";
import { dirname, resolve } from "node:path";

const HERE = dirname(new URL(import.meta.url).pathname);
const REPO_ROOT = resolve(HERE, "../..");
const TRANSPLIT_CANDIDATES = [
  process.env.ZTRANSPLIT,
  resolve(HERE, "../Z/.zig-cache/host/transplit-z"),
  resolve(HERE, "zig-out/bin/transplit-z"),
].filter(Boolean);

const TRANSPLIT = TRANSPLIT_CANDIDATES.find((p) => existsSync(p));
if (!TRANSPLIT) {
  throw new Error("transplit-z binary not found; run lang/Z/z first");
}

const CONVERGED_ALIASES = {
  "@converged/core": resolve(REPO_ROOT, "platform/converged/core/src/index.sz"),
  "@converged/ui": resolve(REPO_ROOT, "platform/converged/ui/src/index.sz"),
  "@converged/design-system": resolve(REPO_ROOT, "platform/converged/design-system/tokens.sz"),
};

export function createZPlugin(opts = {}) {
  const externalSet = new Set(opts.external || []);
  return {
    name: "z-transplit",
    setup(build) {
      build.onResolve({ filter: /^@converged\// }, (args) => {
        if (externalSet.has(args.path)) {
          return { path: args.path, external: true };
        }
        const mapped = CONVERGED_ALIASES[args.path];
        if (mapped && existsSync(mapped)) {
          return { path: mapped };
        }
      });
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
        let contents = proc.stdout.toString();
        for (const [spec, targetPath] of Object.entries(CONVERGED_ALIASES)) {
          if (!externalSet.has(spec) && existsSync(targetPath)) {
            contents = contents
              .replaceAll(`"${spec}"`, JSON.stringify(targetPath))
              .replaceAll(`'${spec}'`, JSON.stringify(targetPath));
          }
        }
        return {
          contents,
          loader: "js",
        };
      });
    },
  };
}

export const zPlugin = createZPlugin();

// When loaded via `bun --preload ...`, register the runtime plugin automatically.
if (typeof Bun !== "undefined" && typeof Bun.plugin === "function") {
  Bun.plugin(zPlugin);
}
