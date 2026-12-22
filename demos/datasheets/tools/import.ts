#!/usr/bin/env bun
/**
 * Native Bun/TypeScript importer for the Datasheets demo.
 * Compiles service/datasheets.ts to zRun bytecode, compresses web/dist SPA assets
 * and PDFs with LZ4 into BuddyBlocks, and publishes everything over WT/NRPC.
 */
import { dlopen, FFIType, ptr, CString } from "bun:ffi";
import { createHash } from "crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from "fs";
import { tmpdir } from "os";
import { basename, join, resolve } from "path";

const ROOT = resolve(import.meta.dir, "../../..");
const DEMO_DIR = join(ROOT, "demos/datasheets");
const RD_DIR = join(ROOT, "rd/datasheets-tools");
const ZRUN_COMPILE = join(ROOT, "libs/zRun/zig-out/bin/zrun-compile");
const GATEWAY_SO = join(ROOT, "rutines/quic-transport/zig-out/lib/libdetonation_gateway.so");

const LIMIT = 1 << 20;
const CHUNK = 960 * 1024;
const SCHEMA = "datasheet/v1";
const CALL_STRUCT_SIZE = 64;

const gateway = dlopen(GATEWAY_SO, {
  detonation_nrpc_batch: {
    args: [FFIType.ptr, FFIType.u16, FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.u16],
    returns: FFIType.i64,
  },
});

const lz4 = dlopen("liblz4.so.1", {
  LZ4_compressBound: { args: [FFIType.i32], returns: FFIType.i32 },
  LZ4_compress_default: { args: [FFIType.ptr, FFIType.ptr, FFIType.i32, FFIType.i32], returns: FFIType.i32 },
});

interface Profile {
  address: string;
  port: number;
  packet_size?: number;
  ca_file: string;
  auth: string;
  nodes?: Profile[];
}

type RpcReq = [service: string, method: string, args: unknown];

function cstr(s: string): Uint8Array {
  const b = new TextEncoder().encode(s + "\0");
  return b;
}

function sha256Hex(data: Uint8Array): string {
  return createHash("sha256").update(data).digest("hex");
}

function padBuddy(data: Uint8Array): Uint8Array {
  if (data.length === 0 || data.length > LIMIT) throw new Error(`Invalid Buddy block length: ${data.length}`);
  let size = 4096;
  while (size < data.length) size <<= 1;
  const out = new Uint8Array(size);
  out.set(data);
  return out;
}

function compressChunk(raw: Uint8Array): { block: Uint8Array; compressedLen: number } {
  if (raw.length === 0 || raw.length > CHUNK) throw new Error(`Invalid LZ4 chunk size: ${raw.length}`);
  const bound = lz4.symbols.LZ4_compressBound(raw.length);
  const compBuf = new Uint8Array(bound);
  const n = lz4.symbols.LZ4_compress_default(ptr(raw), ptr(compBuf), raw.length, bound);
  if (n <= 0) throw new Error("LZ4 compression failed");
  const payload = new Uint8Array(8 + n);
  const dv = new DataView(payload.buffer);
  dv.setUint32(0, n, true);
  dv.setUint32(4, raw.length, true);
  payload.set(compBuf.subarray(0, n), 8);
  return { block: padBuddy(payload), compressedLen: n };
}

function rpc(profile: Profile, requests: RpcReq[]): any[] {
  if (requests.length < 1 || requests.length > 32) throw new Error("Invalid batch size");
  const callsBuf = new ArrayBuffer(requests.length * CALL_STRUCT_SIZE);
  const callsView = new DataView(callsBuf);
  const pinned: Uint8Array[] = [];
  const outputs: Uint8Array[] = [];

  for (let i = 0; i < requests.length; i++) {
    const [service, method, args] = requests[i];
    const svcBuf = cstr(service);
    const methBuf = cstr(method);
    const isRaw = args instanceof Uint8Array;
    const bodyBuf = isRaw ? args : new TextEncoder().encode(JSON.stringify(args));
    const outCap = method === "put_raw" || method === "put_batch" ? 4096 : 2 * LIMIT;
    const outBuf = new Uint8Array(outCap);
    pinned.push(svcBuf, methBuf, bodyBuf);
    outputs.push(outBuf);

    const base = i * CALL_STRUCT_SIZE;
    callsView.setBigUint64(base + 0, BigInt(ptr(svcBuf)), true);
    callsView.setBigUint64(base + 8, BigInt(ptr(methBuf)), true);
    callsView.setBigUint64(base + 16, BigInt(ptr(bodyBuf)), true);
    callsView.setBigUint64(base + 24, BigInt(bodyBuf.length), true);
    callsView.setUint8(base + 32, isRaw ? 1 : 0);
    callsView.setBigUint64(base + 40, BigInt(ptr(outBuf)), true);
    callsView.setBigUint64(base + 48, BigInt(outCap), true);
    callsView.setBigUint64(base + 56, 0n, true);
  }

  const hostBuf = cstr(profile.address);
  const caBuf = cstr(profile.ca_file);
  const authBuf = cstr(profile.auth);
  const callsU8 = new Uint8Array(callsBuf);

  const status = Number(
    gateway.symbols.detonation_nrpc_batch(
      ptr(hostBuf),
      profile.port,
      ptr(caBuf),
      ptr(authBuf),
      ptr(callsU8),
      BigInt(requests.length),
      profile.packet_size ?? 8192,
    ),
  );

  // Keep pinned buffers alive across FFI call.
  void pinned.length;

  if (status < 0) throw new Error(`QUIC batch failed (${status})`);
  if (status > 0) {
    const idx = status - 1;
    const written = Number(callsView.getBigUint64(idx * CALL_STRUCT_SIZE + 56, true));
    const msg = new TextDecoder().decode(outputs[idx].subarray(0, written));
    throw new Error(`${requests[idx][0]}.${requests[idx][1]} failed: ${msg}`);
  }

  return requests.map((req, i) => {
    const written = Number(callsView.getBigUint64(i * CALL_STRUCT_SIZE + 56, true));
    const slice = outputs[i].subarray(0, written);
    return req[1] === "get_raw" ? slice : JSON.parse(new TextDecoder().decode(slice));
  });
}

function publishBlocks(profile: Profile, items: Array<[string, Uint8Array]>, replicas: number): void {
  const unique = new Map<string, Uint8Array>();
  for (const [h, b] of items) unique.set(h, b);
  const entries = Array.from(unique.entries());
  const local = (profile.nodes?.length ?? 1) === 1;

  const groups: Array<Array<[string, Uint8Array]>> = [];
  for (const entry of entries) {
    const b = entry[1];
    const last = groups[groups.length - 1];
    const lastBytes = last ? last.reduce((s, x) => s + x[1].length, 0) : 0;
    if (!local || !last || last.length === 8 || lastBytes + b.length > LIMIT + 256 * 1024) {
      groups.push([entry]);
    } else {
      last.push(entry);
    }
  }

  for (let i = 0; i < groups.length; i += 8) {
    const slice = groups.slice(i, i + 8);
    const calls: RpcReq[] = slice.map((group) => {
      if (group.length === 1) {
        const body = new Uint8Array(1 + group[0][1].length);
        body[0] = replicas;
        body.set(group[0][1], 1);
        return ["mosaic", "put_raw", body];
      }
      const totalBytes = group.reduce((s, x) => s + x[1].length, 0);
      const body = new Uint8Array(1 + group.length + totalBytes);
      body[0] = group.length;
      let off = 1 + group.length;
      for (let j = 0; j < group.length; j++) {
        const len = group[j][1].length;
        body[1 + j] = Math.log2(len) - 12;
        body.set(group[j][1], off);
        off += len;
      }
      return ["mosaic", "put_batch", body];
    });
    rpc(profile, calls);
  }
}

function prepareBlob(raw: Uint8Array) {
  const blocks: Uint8Array[] = [];
  const hashes: string[] = [];
  let compressedSize = 0;
  for (let off = 0; off < raw.length; off += CHUNK) {
    const { block, compressedLen } = compressChunk(raw.subarray(off, Math.min(off + CHUNK, raw.length)));
    blocks.push(block);
    hashes.push(sha256Hex(block));
    compressedSize += compressedLen;
  }
  return {
    items: blocks.map((b, i): [string, Uint8Array] => [hashes[i], b]),
    meta: {
      codec: "lz4",
      raw_size: raw.length,
      sha256: sha256Hex(raw),
      compressed_size: compressedSize,
      blocks: hashes,
    },
  };
}

function deployService(profile: Profile, replicas: number): void {
  const td = mkdtempSync(join(tmpdir(), "datasheets-svc-"));
  try {
    const tsSrc = join(DEMO_DIR, "service/datasheets.ts");
    const jsOut = join(td, "datasheets.js");
    const build = Bun.spawnSync(["bun", "build", tsSrc, "--target", "browser", "--outfile", jsOut]);
    if (build.exitCode !== 0) throw new Error(`bun build failed: ${build.stderr.toString()}`);

    const comp = Bun.spawnSync([ZRUN_COMPILE, jsOut]);
    if (comp.exitCode !== 0) throw new Error(`zrun-compile failed: ${comp.stderr.toString()}`);
    const code = new Uint8Array(comp.stdout);
    if (code.length > 4096) throw new Error(`zRun bytecode too large: ${code.length}`);
    const block = padBuddy(code);
    const digest = sha256Hex(block);
    publishBlocks(profile, [[digest, block]], replicas);
    rpc(profile, [["config", "set", ["/services/datasheets", { hash: digest, length: code.length }]]]);
    console.log(`[import] Deployed zRun service 'datasheets' (${code.length} B, hash=${digest.slice(0, 12)}...)`);
  } finally {
    rmSync(td, { recursive: true, force: true });
  }
}

function uploadSpa(profile: Profile, replicas: number): void {
  const dist = join(DEMO_DIR, "web/dist");
  const fileSpecs: Array<[string[], string, string]> = [
    [["/", "/index.html"], "index.html", "text/html; charset=utf-8"],
    [["/styles.css"], "styles.css", "text/css; charset=utf-8"],
    [["/main.js"], "main.js", "application/javascript; charset=utf-8"],
    [["/converged-core.wasm"], "converged-core.wasm", "application/wasm"],
  ];
  const files: Record<string, any> = {};
  for (const [paths, fname, mime] of fileSpecs) {
    const raw = new Uint8Array(readFileSync(join(dist, fname)));
    const { items, meta } = prepareBlob(raw);
    publishBlocks(profile, items, replicas);
    const entry = { mime, ...meta };
    for (const p of paths) files[p] = entry;
    console.log(`[import] Uploaded SPA asset '${fname}' (${raw.length} B -> ${meta.blocks.length} block(s))`);
  }

  const siteRoot = {
    schema: "site/v1",
    files,
    routes: [
      { method: "GET", path: "/api/cluster", kind: "cluster_info" },
      {
        method: "GET",
        path: "/api/search",
        kind: "script",
        service: "datasheets",
        script_method: "search",
        args: [
          { query: "q", default: "" },
          { query: "limit", type: "int", default: 30 },
          { query: "offset", type: "int", default: 0 },
          { query: "mode", default: "prefix" },
        ],
      },
      {
        method: "GET",
        prefix: "/api/datasheet/",
        suffix: ".pdf",
        kind: "script_blob",
        service: "datasheets",
        script_method: "manifest",
        meta_field: "meta",
        mime: "application/pdf",
        disposition: "inline",
        param_hex: true,
        param_lower: true,
      },
    ],
  };

  const siteBlock = padBuddy(new TextEncoder().encode(JSON.stringify(siteRoot)));
  const siteHash = sha256Hex(siteBlock);
  publishBlocks(profile, [[siteHash, siteBlock]], replicas);
  rpc(profile, [["config", "set", ["/http/site", siteHash]]]);
  console.log(`[import] Published site root block /http/site=${siteHash.slice(0, 12)}... (${siteBlock.length} B)`);
}

function readZipMember(archivePath: string, member: string): Uint8Array {
  const res = Bun.spawnSync(["unzip", "-p", archivePath, member]);
  if (res.exitCode !== 0) throw new Error(`unzip failed for ${member}: ${res.stderr.toString()}`);
  return new Uint8Array(res.stdout);
}

function main() {
  const args = process.argv.slice(2);
  let profilePath = "";
  let archivePath = resolve(ROOT, "../datasheets.zip");
  let catalogPath = join(RD_DIR, "out/catalog.ndjson");
  let maxPdfs = 10;
  let replicas = 1;

  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--profile") profilePath = args[++i];
    else if (args[i] === "--archive") archivePath = args[++i];
    else if (args[i] === "--catalog") catalogPath = args[++i];
    else if (args[i] === "--max-pdfs") maxPdfs = Number(args[++i]);
    else if (args[i] === "--replicas") replicas = Number(args[++i]);
  }
  if (!profilePath) {
    console.error("Usage: bun demos/datasheets/tools/import.ts --profile <management.json> [--max-pdfs 10] [--replicas 1]");
    process.exit(1);
  }

  const profile: Profile = JSON.parse(readFileSync(profilePath, "utf8"));
  const nodeCount = profile.nodes?.length ?? 1;
  const effectiveReplicas = Math.min(replicas, nodeCount);

  const t0 = performance.now();
  deployService(profile, effectiveReplicas);
  uploadSpa(profile, effectiveReplicas);

  if (!existsSync(archivePath) || !existsSync(catalogPath)) {
    console.log(`[import] Skipping PDF import (archive or catalog missing)`);
    return;
  }

  const lines = readFileSync(catalogPath, "utf8").split("\n").filter(Boolean);
  const ingestedPdfs = new Set<string>();
  let ingestedParts = 0;
  let pendingBlocks: Array<[string, Uint8Array]> = [];
  let pendingDbCalls: RpcReq[] = [];

  const flush = () => {
    if (pendingBlocks.length > 0) {
      publishBlocks(profile, pendingBlocks, effectiveReplicas);
      pendingBlocks = [];
    }
    for (let i = 0; i < pendingDbCalls.length; i += 16) {
      const replies = rpc(profile, pendingDbCalls.slice(i, i + 16));
      for (const r of replies) {
        if (r && r.error) throw new Error(`datasheets error: ${JSON.stringify(r)}`);
      }
    }
    pendingDbCalls = [];
  };

  for (const line of lines) {
    const rec = JSON.parse(line);
    const sha: string = rec.pdf_sha256;
    if (!ingestedPdfs.has(sha)) {
      if (maxPdfs > 0 && ingestedPdfs.size >= maxPdfs) continue;
      const pdfBytes = readZipMember(archivePath, rec.pdf_zip_member);
      const { items, meta: content } = prepareBlob(pdfBytes);
      if (content.sha256 !== sha || pdfBytes.length !== rec.pdf_size) {
        throw new Error(`Catalog PDF mismatch for ${rec.mpn}`);
      }
      const metaObj = {
        blocks: content.blocks,
        codec: content.codec,
        compressed_size: content.compressed_size,
        filename: basename(rec.pdf_zip_member),
        mime: "application/pdf",
        raw_size: content.raw_size,
        schema: SCHEMA,
        sha256: content.sha256,
        type: "datasheet",
      };
      const metaBlock = padBuddy(new TextEncoder().encode(JSON.stringify(metaObj)));
      const metaAddr = sha256Hex(metaBlock);
      pendingBlocks.push(...items, [metaAddr, metaBlock]);
      pendingDbCalls.push(["datasheets", "putManifest", [sha, { schema: SCHEMA, meta: metaAddr }]]);
      ingestedPdfs.add(sha);
      console.log(`[import] PDF ${ingestedPdfs.size}/${maxPdfs} ${rec.mpn} (${pdfBytes.length} B, meta=${metaAddr.slice(0, 12)}...)`);
    }

    pendingDbCalls.push([
      "datasheets",
      "put",
      [
        {
          mpn: rec.mpn,
          manufacturer: rec.manufacturer || "",
          category: rec.category || "",
          description: rec.description || "",
          pdf_sha256: sha,
          pdf_size: rec.pdf_size || 0,
        },
      ],
    ]);
    ingestedParts++;
    if (pendingDbCalls.length >= 16 || pendingBlocks.length >= 16) flush();
    if (maxPdfs > 0 && ingestedParts >= maxPdfs * 5) break;
  }
  flush();

  const elapsed = ((performance.now() - t0) / 1000).toFixed(2);
  console.log(`[import] COMPLETE in ${elapsed}s: ${ingestedParts} parts, ${ingestedPdfs.size} PDFs`);
}

main();
