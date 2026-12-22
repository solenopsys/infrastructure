import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile, copyFile, mkdtemp, rm } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';

const root = resolve(import.meta.dir, '../../..');
const out = resolve(process.env.ORGANIC_BUILD_DIR || join(root, 'tools/organic/zig-out/bin'));
const compiler = resolve(process.env.ZRUN_COMPILER || join(root, 'libs/zRun/zig-out/bin/zrun-compile'));
function run(args: string[], cwd: string) {
  const result = Bun.spawnSync(args, { cwd, stdout: 'pipe', stderr: 'pipe' });
  if (result.exitCode !== 0) throw new Error(`${args.join(' ')} failed:\n${result.stderr.toString()}`);
  return result.stdout;
}

const executePlugin = join(root, 'tools/organic/plugins/execute');
run(['zig', 'build'], executePlugin);
const tmp = await mkdtemp(join(tmpdir(), 'organic-revolution-image-'));
try {
  const entry = join(tmp, 'entry.ts');
  await writeFile(entry, `import factory from ${JSON.stringify(join(root, 'tools/organic/commands/revolution-image.ts'))};\nvar request = JSON.parse(__host(""));\nfactory().processCommand(request.cli.command, request.cli.param);\n`);
  const bundle = await Bun.build({ entrypoints: [entry], target: 'browser', format: 'esm', minify: { syntax: false, whitespace: true, identifiers: false }, write: false });
  if (!bundle.success || bundle.outputs.length !== 1) throw new Error(`Bundle failed: ${bundle.logs.join('\n')}`);
  const source = join(tmp, 'bundle.js');
  await writeFile(source, await bundle.outputs[0].text());
  const bytecode = run([compiler, source], root);
  const digest = createHash('sha256').update(bytecode).digest('hex');
  await mkdir(join(out, 'artifacts/bl'), { recursive: true });
  await mkdir(join(out, 'plugins'), { recursive: true });
  await copyFile(join(executePlugin, 'zig-out/lib/libexecute.so'), join(out, 'plugins/execute.so'));
  const indexPath = join(out, 'organic.json');
  let index: any;
  try { index = JSON.parse(await readFile(indexPath, 'utf8')); }
  catch (error: any) { if (error.code !== 'ENOENT') throw error; index = { version: 1, encoding: 'identity', artifacts: {} }; }
  await writeFile(join(out, 'artifacts/bl/revolution-image.zbc'), bytecode);
  index.artifacts['bl/revolution-image'] = digest;
  index.revision = createHash('sha256').update(JSON.stringify(Object.fromEntries(Object.entries(index.artifacts).sort(([a], [b]) => a.localeCompare(b))))).digest('hex');
  await writeFile(indexPath, JSON.stringify(index, null, 2) + '\n');
  console.log(`Installed Organic revolution-image section in ${out}`);
} finally { await rm(tmp, { recursive: true, force: true }); }
