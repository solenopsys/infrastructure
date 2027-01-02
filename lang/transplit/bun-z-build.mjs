#!/usr/bin/env bun
// Bundle .sz / .xz entrypoints using Bun.build + our transplit-z plugin.
// Usage: bun lang/transplit/bun-z-build.mjs <entry1> [entry2 ...] --outdir <dir>
//        [--outfile <file>] [--target browser] [--minify] [--sourcemap [linked|external|inline|none]]
//        [--external <specifier>]... [--naming <pattern>]
import { createZPlugin } from "./bun-z-plugin.mjs";

const args = process.argv.slice(2);
const entrypoints = [];
const external = [];
let outdir = null;
let outfile = null;
let target = "browser";
let minify = false;
let format = "esm";
let sourcemap = "none";
let naming = undefined;

for (let i = 0; i < args.length; i += 1) {
  const a = args[i];
  if (a === "--outdir") outdir = args[++i];
  else if (a === "--outfile") outfile = args[++i];
  else if (a === "--target") target = args[++i];
  else if (a === "--format") format = args[++i];
  else if (a === "--naming") naming = args[++i];
  else if (a === "--external") external.push(args[++i]);
  else if (a === "--minify") minify = true;
  else if (a === "--sourcemap") {
    const next = args[i + 1];
    if (next && !next.startsWith("-") && ["linked", "external", "inline", "none"].includes(next)) {
      sourcemap = args[++i];
    } else {
      sourcemap = "linked";
    }
  } else if (a.startsWith("--sourcemap=")) {
    sourcemap = a.slice("--sourcemap=".length);
  } else {
    entrypoints.push(a);
  }
}

if (entrypoints.length === 0) {
  console.error("Usage: bun-z-build.mjs <entry...> [--outdir <dir> | --outfile <file>] [--target browser] [--minify] [--sourcemap] [--external <pkg>]");
  process.exit(1);
}

const buildConfig = {
  entrypoints,
  outdir: outdir || undefined,
  target,
  minify,
  format,
  external,
  sourcemap,
  plugins: [createZPlugin({ external })],
};
if (naming) {
  buildConfig.naming = naming;
}

const result = await Bun.build(buildConfig);

if (!result.success) {
  for (const log of result.logs) console.error(log);
  process.exit(1);
}

if (outfile) {
  const primary = result.outputs.find((o) => o.kind === "entry-point") || result.outputs[0];
  await Bun.write(outfile, await primary.text());
  const mapOut = result.outputs.find((o) => o.kind === "sourcemap");
  if (mapOut) {
    await Bun.write(`${outfile}.map`, await mapOut.text());
  }
}
