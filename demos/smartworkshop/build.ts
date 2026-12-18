import { generateClient } from "../../services/generator";
import { mkdirSync, writeFileSync, readdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
const dir = import.meta.dir;
const output = resolve(dir, "zig-out");
mkdirSync(output, { recursive: true });
const compiler = resolve(dir, "../../libs/zRun/zig-out/bin/zrun-compile");
const names = process.argv.slice(2);
for (const name of names.length
	? names
	: readdirSync(dir)
			.filter(
				(f) => f.endsWith(".ts") && !["build.ts", "streams.ts"].includes(f),
			)
			.map((f) => f.slice(0, -3))) {
	if (!/^[a-z]+$/.test(name)) throw Error("invalid service name");
	generateClient(
		process.env.CONVERGED_MODULES ||
			resolve(dir, "../../../business/converged/modules"),
		output,
		name,
	);
	const source = resolve(output, name + ".ts");
	writeFileSync(
		source,
		`import {service} from "../${name}"
import {dispatch} from "../../../services/nrpc"
print(JSON.stringify(dispatch(JSON.parse(__host("")),service)))`,
	);
	const bundle = await Bun.build({
		entrypoints: [source],
		target: "browser",
		format: "esm",
	});
	if (!bundle.success) throw bundle.logs;
	const js = await bundle.outputs[0].text();
	const file = output + "/" + name + ".js";
	writeFileSync(file, js);
	const code = execFileSync(compiler, [file]);
	console.log(name, code.length);
	if (code.length > 131072) throw Error("service exceeds VM size");
	writeFileSync(output + "/" + name + ".zbc", code);
}
if (!names.length) {
	const legacy = await Bun.build({
		entrypoints: [resolve(dir, "commands/upgrade.ts")],
		target: "browser",
		format: "esm",
	});
	if (!legacy.success) throw legacy.logs;
	const old = resolve(output, "orders-v1.js");
	writeFileSync(old, await legacy.outputs[0].text());
	writeFileSync(
		resolve(output, "orders-v1.zbc"),
		execFileSync(compiler, [old]),
	);
	const bundle = await Bun.build({
		entrypoints: [resolve(dir, "commands/workshop.ts")],
		target: "browser",
		format: "esm",
	});
	if (!bundle.success) throw bundle.logs;
	const script = resolve(output, "workshop.js");
	writeFileSync(script, await bundle.outputs[0].text());
	mkdirSync(resolve(output, "artifacts/demo"), { recursive: true });
	writeFileSync(
		resolve(output, "artifacts/demo/workshop.zbc"),
		execFileSync(compiler, [script]),
	);
	writeFileSync(
		resolve(output, "organic.json"),
		JSON.stringify({ artifacts: { "demo/workshop": {} } }),
	);
}
