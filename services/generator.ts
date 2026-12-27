// Build-time adapter for the metadata format emitted by Converged's NRPC generator.
// Generated clients use type-only imports. No backend or ORM runtime is bundled.
import { readFileSync, writeFileSync } from "node:fs";
import { relative, resolve } from "node:path";

export function generateClient(modules: string, out: string, name: string, extension: "ts" | "sz" = "ts") {
	const source = readFileSync(
		resolve(modules, "generated/g-" + name + "/src/index.ts"),
		"utf8",
	);
	const start = "export const metadata: ServiceMetadata = ";
	const raw = source.split(start)[1]?.split("\n};")[0];
	if (!raw) throw new Error("Missing service metadata for " + name);
	const meta = JSON.parse(raw + "\n}");
	if (meta.serviceName !== name) throw new Error("Service name mismatch");
	const contract = relative(
		out,
		resolve(modules, "types", meta.filePath),
	).replace(/\.ts$/, "");
	const client = relative(out, resolve(import.meta.dir, "client"));
	const methods = meta.methods.map(
		(m: { name: string; parameters: unknown[] }) => {
			const params = m.parameters.map((_, i) => "p" + i).join(",");
			return (
				m.name +
				":(" +
				params +
				")=>invoke(send," +
				JSON.stringify(name) +
				"," +
				JSON.stringify(m.name) +
				",[" +
				params +
				"],auth,operationId)"
			);
		},
	);
	writeFileSync(
		resolve(out, name + ".client." + extension),
		`
import type {${meta.interfaceName} as Contract} from "${contract}"
import {invoke,type Client,type Transport} from "${client}"
export function createClient(send:Transport,auth:string,operationId?:string):Client<Contract>{
  return {
    ${methods.join(",\n    ")}
  }
}
`,
	);
}
