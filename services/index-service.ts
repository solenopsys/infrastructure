import type { QueryService } from "./nrpc";
import { tableQuery } from "./table";

// Index rows contain identifiers and searchable metadata only.
export function indexService(schema: any, routes: any): QueryService {
	return { handle(input) {
		if (input.phase !== "request") {
			const state = input.state;
			if (state.method === "migrate") return { reply: { version: 1, applied: input.result } };
			if (state.action === "insert") return { reply: state.record };
			if (state.action === "delete") return { reply: input.result === 1 };
			return { reply: input.result };
		}
		const method = input.method, args = input.args || [], last = args.length ? args[args.length - 1] : null;
		const meta = last && last.$nrpc ? last.$nrpc : null;
		if (method === "migrate") return { state: { method }, query: tableQuery("1", { kind: "create", tables: schema }) };
		const route = routes[method];
		if (!route) throw "unknown_method";
		const p = args[0], fields = route.fields || [], rows: string[][] = [];
		if (route.action === "insert") {
			if (!p || typeof p !== "object" || Array.isArray(p)) throw "invalid_arguments";
			const row: string[] = [];
			for (const field of fields) {
				const value = p[field];
				if (typeof value !== "string" || !value.trim() || value.length > 512) throw "invalid_arguments";
				row.push(value.trim());
			}
			rows.push(row);
		} else if (route.filter) {
			if (typeof p !== "string" || !p.trim() || p.length > 512) throw "invalid_arguments";
			rows.push([p.trim()]);
		}
		const plan: any = { kind: route.action, table: route.table };
		if (route.action === "insert") plan.fields = fields;
		if (route.filter) plan.filter = route.filter;
		if (route.order) plan.order = route.order;
		const query: any = tableQuery("1", plan, rows, route.order ? (route.filter ? args[1] : p) || {} : {});
		if (meta && meta.operationId) query.operationId = meta.operationId;
		return { state: { method, action: route.action, record: p }, query };
	} };
}
