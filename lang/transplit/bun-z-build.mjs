#!/usr/bin/env bun
// Bundle .sz / .xz entrypoints using Bun.build + our transplit-z plugin.
// Usage: bun lang/transplit/bun-z-build.mjs <entry1> [entry2 ...] --outdir <dir> [--outfile <file>] [--target browser] [--minify]
import { zPlugin } from "./bun-z-plugin.mjs";

const args = process.argv.slice(2);
const entrypoints = [];
let outdir = null;
let outfile = null;
let target = "browser";
let minify = false;
let format = "esm";

for (let i = 0; i < args.length; i += 1) {
  const a = args[i];
  if (a === "--outdir") outdir = args[++i];
  else if (a === "--outfile") outfile = args[++i];
  else if (a === "--target") target = args[++i];
  else if (a === "--format") format = args[++i];
  else if (a === "--minify") minify = true;
  else entrypoints.push(a);
}

if (entrypoints.length === 0) {
  console.error("Usage: bun-z-build.mjs <entry...> [--outdir <dir> | --outfile <file>] [--target browser] [--minify]");
  process.exit(1);
}

const result = await Bun.build({
  entrypoints,
  outdir: outdir || undefined,
  target,
  minify,
  format,
  plugins: [zPlugin],
});

if (!result.success) {
  for (const log of result.logs) console.error(log);
  process.exit(1);
}

if (outfile) {
  if (result.outputs.length !== 1) {
    console.error(`--outfile expects 1 output, got ${result.outputs.length}`);
    process.exit(1);
  }
  await Bun.write(outfile, await result.outputs[0].text());
}
