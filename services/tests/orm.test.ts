import { expect, test } from "bun:test";
import { dispatch, type Definition } from "../nrpc";
import { restore, type Row } from "../orm";
import { service } from "../../demos/smartworkshop/modules/business/orders.sz";

function evaluate(
	def: Definition,
	records: Row,
	method: string,
	args: any[] = [],
): any {
	const input = {
		phase: "result",
		state: { method, args, time: "2026-01-01T12:00:00Z" },
		result: { head: "4", records: structuredClone(records) },
	};
	return dispatch(input, def);
}

test("upgrade populated orders once, preserving old fields", () => {
	const records = {
		header: { version: 1, revision: 3, lengths: { orders: 2 }, count: 0 },
		r_orders_0: { id: "a" },
		r_orders_1: { id: "b", quantity: 7 },
	};
	const upgraded = evaluate(service, records, "migrate");
	expect(upgraded.state.result).toEqual({ version: 2, applied: 1 });
	expect(upgraded.query.key).toBe("4");
	expect(upgraded.query.value.r_orders_1).toBeUndefined();
	const saved = { ...records, ...upgraded.query.value };
	expect(restore(saved).tables.orders).toEqual([
		{ id: "b", quantity: 7 },
		{ id: "a", quantity: 1 },
	]);
	expect(evaluate(service, saved, "migrate")).toEqual({
		reply: { version: 2, applied: 0 },
	});
	expect(evaluate({ ...service, migrations: [] }, saved, "migrate")).toEqual({
		error: "schema_too_new",
	});
});
test("failed migration emits no write", () => {
	const broken: Definition = {
		...service,
		migrations: [
			...service.migrations,
			(tables) => {
				tables.orders = [];
				throw "bad_upgrade";
			},
		],
	};
	expect(evaluate(broken, {}, "migrate")).toEqual({ error: "bad_upgrade" });
});
test("retries return the original result after a later patch", () => {
	const meta = { $nrpc: { operationId: "create-42" } };
	const params = [{ productionMethod: "fdm", modelName: "gear" }, meta];
	const created = evaluate(service, {}, "createOrder", params);
	const id = created.state.result;
	const records = created.query.value;
	const patch = evaluate(service, records, "patchOrder", [
		id,
		{ status: "queued" },
	]);
	const saved = { ...records, ...patch.query.value };
	expect(evaluate(service, saved, "createOrder", params)).toEqual({
		reply: id,
	});
	expect(
		evaluate(service, saved, "createOrder", [{ modelName: "other" }, meta]),
	).toEqual({ error: "conflict" });
	expect(evaluate(service, saved, "getOrder", [id]).reply.status).toBe(
		"queued",
	);
});
