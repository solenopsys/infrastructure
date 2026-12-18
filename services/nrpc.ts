import {
	migrate,
	transaction,
	type Tx,
	type Migration,
	type Row,
	restore,
	changes,
} from "./orm";
export type Handler = (tx: Tx, method: string, args: any[]) => any;
export type Definition = {
	handle?: never;
	layout?: "tables" | "columns" | "kv";
	block?: boolean;
	schemas?: Record<
		string,
		Record<string, "text" | "int" | "float" | "boolean">
	>;
	migrations: Migration[];
	run: Handler;
};
export type QueryService = { handle: (input: Row) => Row };
export function dispatch(input: Row, service: Definition | QueryService) {
	try {
		if (service.handle) return service.handle(input);
		if (input.phase === "request") {
			return {
				state: {
					method: input.method,
					args: input.args,
					time: input.time,
					epochMs: input.epochMs,
				},
				query: {
					entity: service.layout || "tables",
					op: service.block ? "readBlock" : "readRows",
				},
			};
		}
		if (input.state.done) return { reply: input.state.result };
		const req = input.state,
			args = req.args,
			method = req.method;
		const meta = args.length ? args[args.length - 1] : null;
		const opts = meta && meta.$nrpc ? meta.$nrpc : {};
		const params = meta && meta.$nrpc ? args.slice(0, args.length - 1) : args;
		const records = input.result.records || {};
		const before: Row = {};
		for (const key of Object.keys(records))
			before[key] = JSON.stringify(records[key]);
		const db =
			service.block && input.result.snapshot
				? input.result.snapshot
				: restore(records);
		const old = db.version;
		migrate(db, service.migrations);
		const tx = transaction(db, req.time || "", req.epochMs || 0);
		const signature = JSON.stringify([method, params]);
		if (opts.operationId) {
			const prior = db.receipts.find((r: Row) => r.key === opts.operationId);
			if (prior) {
				if (signature !== prior.signature) throw "conflict";
				return { reply: prior.result };
			}
		}
		let result =
			method === "migrate"
				? { version: db.version, applied: db.version - old }
				: service.run(tx, method, params.concat([null, null, null, null]));
		if (result === undefined) result = null;
		if (!tx.dirty && old === db.version) return { reply: result };
		db.revision++;
		if (opts.operationId)
			db.receipts.push({ key: opts.operationId, signature, result });
		return {
			state: { done: true, result },
			query: {
				op: service.block ? "commitBlock" : "commitRows",
				entity: service.layout || "tables",
				key: input.result.head,
				schemas: service.schemas || null,
				value: service.block ? db : changes(db, before),
			},
		};
	} catch (e) {
		return { error: typeof e === "string" ? e : "invalid_arguments" };
	}
}
