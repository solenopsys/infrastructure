import { expect, test } from "bun:test";
import { dispatch } from "../../../services/nrpc";
import { service } from "../modules/analytics/logs/service";

const now = 1780000000123;
const entry = { level: 2, code: 0, source: "machine", message: "work started" };
function request(method: string, ...args: unknown[]) {
	return dispatch({ phase: "request", method, args, epochMs: now }, service);
}

test("migration explicitly declares typed native columns before ingest", () => {
	const action = request("migrate");
	expect(action.query).toMatchObject({
		entity: "columns",
		op: "createColumns",
		key: "3",
		schemas: {
			columns: {
				ts: "int",
				source: "text",
				level: "int",
				code: "int",
				message: "text",
			},
		},
	});
	expect(request("writeBatch", [entry, {}])).toEqual({
		error: "invalid_arguments",
	});
	expect(request("describeSelection", "other")).toEqual({
		error: "invalid_arguments",
	});
});

test("one append per batch, stable clock default, zero timestamp and receipt", () => {
	const action = request("writeBatch", [entry, { ...entry, ts: 0 }], {
		$nrpc: { operationId: "a" },
	});
	expect(action.query).toEqual({
		entity: "columns",
		key: "3",
		op: "appendColumns",
		value: [
			[null, "machine", 2, 0, "work started"],
			[0, "machine", 2, 0, "work started"],
		],
		prefix: "ts",
		now,
		operationId: "a",
	});
	expect(dispatch({ state: action.state, result: 2 }, service)).toEqual({
		reply: 2,
	});
});

test("query pushes predicates, ordering and deep pagination to storage", () => {
	const action = request("listCold", {
		offset: 19900,
		limit: 100,
		source: "machine",
		code: 0,
		filter: { ts: { between: [0, now] }, level: { in: [2, 3] } },
	});
	expect(action.query).toMatchObject({
		op: "scanColumns",
		prefix: "sealed",
		offset: 19900,
		limit: 100,
		value: {
			desc: "ts",
			rules: [
				["ts", "gte", 0],
				["ts", "lte", now],
				["level", "in", [2, 3]],
				["source", "eq", "machine"],
				["code", "eq", 0],
			],
		},
	});
	expect(request("listHot", { limit: 0 }).query.limit).toBe(0);
	expect(request("listHot", { offset: -1 })).toEqual({
		error: "invalid_arguments",
	});
	expect(request("listHot", { limit: 101 })).toEqual({
		error: "invalid_arguments",
	});
	expect(request("inspectLogs", {}).query).toMatchObject({
		limit: 0,
		prefix: "active",
	});
	expect(request("archiveHotToCold").query.op).toBe("sealColumns");
});
