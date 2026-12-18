import type { QueryService } from "../../../../../services/nrpc";
import type { Row } from "../../../../../services/orm";
import { tableQuery, analyze } from "../../../../../services/table";
import { plans } from "./stores/model";
function text(v: any) {
	if (typeof v !== "string" || !v.trim() || v.length > 512)
		throw "invalid_arguments";
	return v.trim();
}
function bind(m: string, p: any, b: any) {
	if (m === "migrate" || m === "countClients" || m === "countContacts")
		return tableQuery("1", plans[m]);
	if (m === "createClient")
		return tableQuery("1", plans.createClient, [[text(p.id), text(p.name)]]);
	if (m === "createContact")
		return tableQuery("1", plans.createContact, [
			[text(p.id), text(p.clientId), text(p.type), text(p.value)],
		]);
	if (
		m === "insertClients" ||
		m === "insertContacts" ||
		m === "deleteClients"
	) {
		if (!Array.isArray(p) || !p.length || p.length > 256)
			throw "invalid_arguments";
		const rows: string[][] = [];
		for (const row of p) {
			if (m === "deleteClients") rows.push([text(row)]);
			else if (m === "insertClients") rows.push([text(row[0]), text(row[1])]);
			else rows.push([text(row[0]), text(row[1]), text(row[2]), text(row[3])]);
		}
		return tableQuery(
			"1",
			m === "deleteClients"
				? plans.deleteClient
				: m === "insertClients"
					? plans.createClient
					: plans.createContact,
			rows,
		);
	}
	if (m === "listClients") return tableQuery("1", plans.listClients, [], p || {});
	if (m === "listContacts" || m === "joinContacts")
		return tableQuery("1", plans[m], [[text(p)]], b || {});
	if (
		m === "getClient" ||
		m === "getContact" ||
		m === "deleteClient" ||
		m === "deleteContact"
	)
		return tableQuery("1", plans[m], [[text(p)]]);
	if (m === "updateClient")
		return tableQuery("1", plans.updateClient, [[text(b), text(p)]]);
	if (m === "updateContact") {
		if (!b || b.clientId != null || b.id != null) throw "invalid_arguments";
		if (b.type != null && b.value != null)
			return tableQuery("1", plans.updateContact, [
				[text(b.type), text(b.value), text(p)],
			]);
		if (b.type != null)
			return tableQuery("1", plans.updateType, [[text(b.type), text(p)]]);
		if (b.value != null)
			return tableQuery("1", plans.updateValue, [[text(b.value), text(p)]]);
		throw "invalid_arguments";
	}
	throw "unknown_method";
}
function complete(m: string, rows: string[][], r: any) {
	if (m === "migrate") return { version: 1, applied: r };
	if (m === "createClient") return { id: rows[0][0], name: rows[0][1] };
	if (m === "createContact")
		return {
			id: rows[0][0],
			clientId: rows[0][1],
			type: rows[0][2],
			value: rows[0][3],
		};
	if (m === "deleteClient" || m === "deleteContact") return r === 1;
	return r;
}
export const service: QueryService = {
	handle: (input: Row) => {
		if (input.phase !== "request")
			return {
				reply: complete(input.state.method, input.state.rows, input.result),
			};
		const method = input.method,
			args = input.args;
		const last = args.length ? args[args.length - 1] : null;
		const hasMeta = last && last.$nrpc;
		const n = hasMeta ? args.length - 1 : args.length;
		if (method === "explainContacts")
			return {
				state: { method },
				query: analyze(
					tableQuery("1", plans.listContacts, [[text(n > 0 ? args[0] : null)]]),
				),
			};
		const query: Row = bind(
			method,
			n > 0 ? args[0] : null,
			n > 1 ? args[1] : null,
		);
		if (hasMeta) query.operationId = text(last.$nrpc.operationId);
		return {
			state: {
				method,
				rows:
					method === "createClient" || method === "createContact"
						? query.value.rows
						: [],
			},
			query,
		};
	},
};
