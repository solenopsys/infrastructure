import type { Row } from "./orm";

type Spec = {
	name: string;
	version: number;
	fields: Record<string, "int" | "text">;
	legacy?: Row;
	clock?: string;
};

// Each action crosses the VM boundary once. A page or a scalar comes back.
export function columnEntity(spec: Spec) {
	const key = "" + spec.version,
		entity = spec.name;
	const schemas: Row = {};
	schemas[entity] = spec.fields;
	return {
		create: () => ({
			entity,
			key,
			op: "createColumns",
			schemas,
			value: spec.legacy || {},
		}),
		append: (rows: unknown[][], now: number, operationId: string) => ({
			entity,
			key,
			op: "appendColumns",
			value: rows,
			operationId,
			now,
			prefix: spec.clock || "",
		}),
		seal: (operationId: string) => ({
			entity,
			key,
			op: "sealColumns",
			operationId,
		}),
		scan: (
			range: "active" | "sealed" | "",
			value: Row,
			offset = 0,
			limit = 0,
		) => {
			if (
				typeof offset !== "number" ||
				typeof limit !== "number" ||
				offset < 0 ||
				offset > 1000000 ||
				limit < 0 ||
				limit > 100 ||
				offset % 1 ||
				limit % 1
			)
				throw "invalid_arguments";
			return {
				entity,
				key,
				op: "scanColumns",
				prefix: range,
				value,
				offset,
				limit,
			};
		},
	};
}
export function conditions(filter: Row, fields: Row) {
	const rules: any[][] = [];
	for (const name of Object.keys(filter)) {
		const kind = fields[name];
		if (kind !== "int" && kind !== "text") throw "invalid_arguments";
		const val = filter[name];
		const obj = val && typeof val === "object" ? val : { eq: val };
		for (const op of Object.keys(obj)) {
			const arg = obj[op];
			if (op === "between") {
				if (!Array.isArray(arg) || arg.length !== 2) throw "invalid_arguments";
				rules.push([name, "gte", arg[0]]);
				rules.push([name, "lte", arg[1]]);
			} else {
				if (
					op !== "eq" &&
					op !== "gt" &&
					op !== "gte" &&
					op !== "lt" &&
					op !== "lte" &&
					op !== "contains" &&
					op !== "startsWith" &&
					op !== "in"
				)
					throw "invalid_arguments";
				rules.push([name, op, arg]);
			}
		}
	}
	return rules;
}
