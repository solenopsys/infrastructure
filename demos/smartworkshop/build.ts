import { existsSync, readFileSync, mkdirSync, writeFileSync, readdirSync } from "node:fs";
import { generateClient } from "../../services/generator";

import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
const dir = import.meta.dir;
const output = resolve(dir, "zig-out");
const active: string[] = JSON.parse(
	readFileSync(resolve(dir, "active.json"), "utf8"),
);
if (!Array.isArray(active) || new Set(active).size !== active.length)
	throw Error("Expected an array of unique service names");
function modulePath(name: string) {
	const matches = readdirSync(resolve(dir, "modules")).filter((group) => existsSync(resolve(dir, "modules", group, name, "service.ts")));
	if (matches.length !== 1) throw Error("Invalid or ambiguous service: " + name);
	return "modules/" + matches[0] + "/" + name;
}
for (const name of active) {
	if (
		typeof name !== "string" ||
		!/^[a-z]+$/.test(name) ||
		!existsSync(resolve(dir, modulePath(name), "service.ts")) ||
		!existsSync(resolve(dir, modulePath(name), "command.ts"))
	)
		throw Error("Invalid service or missing entrypoint: " + name);
}
if (process.argv[2] === "validate" || process.argv[2] === "plan") {
	if (process.argv[2] === "plan")
		console.log(
			JSON.stringify(
				active.map((name) => ({
					service: name,
					source: modulePath(name) + "/service.ts",
					command: modulePath(name) + "/command.ts",
					transport: "Organic NRPC/WT",
				})),
				null,
				2,
			),
		);
	else console.log("Valid service list");
	process.exit(0);
}
mkdirSync(output, { recursive: true });
const compiler = resolve(dir, "../../libs/zRun/zig-out/bin/zrun-compile");
const names = process.argv.slice(2).filter((x) => x !== "--test-migrations");
const artifacts: Record<string, object> = {};
for (const name of names.length ? names : active) {
	if (!active.includes(name)) throw Error("inactive service: " + name);

	generateClient(
		process.env.CONVERGED_MODULES ||
			resolve(dir, "../../../business/converged/modules"),
		output,
		name,
	);
	await compile(name, modulePath(name) + "/service");
	await command(name);
	artifacts["demo/" + name] = {};
}
if (active.includes("logs") && process.argv.includes("--test-migrations")) {
	await compile("logs-v1", "tests/logs-v1");
	await compile("logs-v2", "tests/logs-v2");
}

async function compile(name: string, module: string) {
	const source = resolve(output, name + ".ts");
	writeFileSync(
		source,
		`import {service} from "../${module}"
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
async function command(name: string) {
	const bundle = await Bun.build({
		entrypoints: [resolve(dir, modulePath(name) + "/command.ts")],
		target: "browser",
		format: "esm",
	});
	if (!bundle.success) throw bundle.logs;
	const script = resolve(output, name + ".command.js");
	writeFileSync(script, await bundle.outputs[0].text());
	mkdirSync(resolve(output, "artifacts/demo"), { recursive: true });
	writeFileSync(
		resolve(output, "artifacts/demo/" + name + ".zbc"),
		execFileSync(compiler, [script]),
	);
}
writeFileSync(resolve(output, "organic.json"), JSON.stringify({ artifacts }));
