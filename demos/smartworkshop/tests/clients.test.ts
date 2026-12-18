import { expect, test } from "bun:test";
import { compileSql } from "../../../services/sql-compiler";
import { dispatch } from "../../../services/nrpc";
import { service } from "../clients";
import { readFileSync } from "node:fs";

const ddl = readFileSync(import.meta.dir + "/../clients.sql", "utf8");
function query(method: string, ...args: any[]) {
	return dispatch({ phase: "request", method, args }, service);
}
test("SQL migration declares primary and covering secondary keys and cascading references", () => {
	const schema = query("migrate").query.value.plan;
	expect(schema.kind).toBe("create");
	expect(schema.tables[0].fields).toEqual(["id", "name"]);
	expect(schema.tables[1].reference).toEqual({
		field: "clientId",
		parent: "clients",
	});
	expect(schema.tables[1].indexes[0].fields).toEqual(["clientId", "id"]);
	expect(() =>
		compileSql(ddl.replace("clients(id)", "clients(name)")),
	).toThrow();
	expect(() => compileSql(ddl.replace("SET name", "SET unknown"))).toThrow();
	expect(() => compileSql(ddl + "DROP TABLE clients;")).toThrow();
});
test("SQL binds values separately and rejects malformed input", () => {
	const name = "O'Neil; SELECT * FROM contacts";
	const stmt = query("createClient", { id: " a ", name }).query;
	expect(stmt.value.rows).toEqual([["a", name]]);
	expect(JSON.stringify(stmt.value.plan)).not.toContain(name);
	expect(
		query("createContact", { id: "x", clientId: "", type: "tel", value: "1" })
			.error,
	).toBe("invalid_arguments");
	expect(query("updateContact", "t", { clientId: "a" }).error).toBe(
		"invalid_arguments",
	);
	expect(query("listClients", { limit: 101 }).error).toBe("invalid_arguments");
	expect(query("sql", "SELECT * FROM clients").error).toBe("unknown_method");
});
test("list and join operations use ordered, bounded reads", () => {
	const read = query("joinContacts", "a", { limit: 10, offset: 11 }).query;
	expect(read).toMatchObject({
		op: "sqlRead",
		offset: 11,
		limit: 10,
		value: {
			plan: { filter: "clientId", order: ["id"], join: "clients" },
			rows: [["a"]],
		},
	});
	expect(query("listClients").query.value.plan.order).toEqual(["name", "id"]);
	expect(query("listContacts", "a").query.value.plan.table).toBe("contacts");
});
