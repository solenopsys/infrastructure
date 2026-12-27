import type { QueryService } from "../../../../../services/nrpc";
import type { Row } from "../../../../../services/orm";
import { columnEntity, conditions } from "../../../../../services/columns";

function describe(objectType: string) {
	if (objectType !== "logs.entry") throw "invalid_arguments";
	return {
		objectType,
		title: "Logs",
		fields: [
			{
				id: "source",
				label: "Source",
				valueType: "string",
				operators: ["eq", "in", "contains"],
			},
			{
				id: "level",
				label: "Level",
				valueType: "number",
				operators: ["eq", "in", "gte", "lte"],
			},
			{
				id: "code",
				label: "Code",
				valueType: "number",
				operators: ["eq", "in"],
			},
			{
				id: "ts",
				label: "Timestamp",
				valueType: "number",
				operators: ["gt", "gte", "lt", "lte", "between"],
			},
			{
				id: "message",
				label: "Message",
				valueType: "string",
				operators: ["contains", "startsWith"],
			},
		],
		filterExample: { level: { gte: 2 } },
		revision: "logs-v1",
	};
}

const fields = {
	ts: "int",
	source: "text",
	level: "int",
	code: "int",
	message: "text",
} as const;
const logs = columnEntity({
	name: "columns",
	version: 3,
	fields,
	clock: "ts",
	legacy: {
		"1": [{ table: "cold", seal: true }, { table: "hot" }],
		"2": [
			{ table: "log_events" },
			{ table: "partition", boundary: "coldCount" },
		],
	},
});

function complete(state: Row, r: Row) {
	if (state.method === "write") return null;
	if (state.method === "listHot" || state.method === "listCold")
		return { items: r.items, totalCount: r.totalCount };
	if (state.method === "inspectLogs") return { totalCount: r.totalCount };
	if (state.method === "getStatistic") {
		const levels = r.groups.level;
		return {
			totalHot: r.count - r.sealed,
			totalCold: r.sealed,
			errors: levels["3"] || 0,
			warnings: levels["2"] || 0,
			byLevel: state.title ? {} : levels,
			bySource: state.title ? {} : r.groups.source,
		};
	}
	return r;
}
export const service: QueryService = {
	handle: (input) => {
		if (input.phase !== "request")
			return { reply: complete(input.state, input.result) };
		const method = input.method,
			args = input.args;
		const last = args.length ? args[args.length - 1] : null;
		const meta = last && last.$nrpc ? last.$nrpc : {};
		const operationId = meta.operationId || "";
		if (typeof operationId !== "string" || operationId.length > 128)
			throw "invalid_arguments";
		const p = args.length ? args[0] : null;
		const state = { method, title: false };
		if (method === "migrate") return { state, query: logs.create() };
		if (method === "describeSelection") return { reply: describe(p) };
		if (method === "write" || method === "writeBatch") {
			const events = method === "write" ? [p] : p;
			if (!Array.isArray(events)) throw "invalid_arguments";
			const rows: any[][] = [];
			for (const e of events) {
				if (
					!e ||
					typeof e.source !== "string" ||
					typeof e.message !== "string" ||
					typeof e.level !== "number" ||
					typeof e.code !== "number" ||
					(e.ts != null && typeof e.ts !== "number")
				)
					throw "invalid_arguments";
				rows.push([
					e.ts == null ? null : e.ts,
					e.source,
					e.level,
					e.code,
					e.message,
				]);
			}
			return { state, query: logs.append(rows, input.epochMs, operationId) };
		}
		if (method === "archiveHotToCold")
			return { state, query: logs.seal(operationId) };
		if (method === "getStatistic") {
			state.title = !!(p && p.some((k: string) => k === "title"));
			return {
				state,
				query: logs.scan("", {
					groups: state.title ? ["level"] : ["level", "source"],
				}),
			};
		}
		if (method === "inspectLogs")
			return {
				state,
				query: logs.scan("active", { rules: conditions(p || {}, fields) }),
			};
		if (method === "listHot" || method === "listCold") {
			const q = p || {};
			const rules = conditions(q.filter || {}, fields);
			for (const name of ["source", "level", "code"])
				if (q[name] != null) rules.push([name, "eq", q[name]]);
			if (q.from_ts != null) rules.push(["ts", "gte", q.from_ts]);
			if (q.to_ts != null) rules.push(["ts", "lte", q.to_ts]);
			return {
				state,
				query: logs.scan(
					method === "listHot" ? "active" : "sealed",
					{ desc: "ts", rules },
					q.offset || 0,
					q.limit == null ? 100 : q.limit,
				),
			};
		}
		throw "unknown_method";
	},
};
