// Reproduce the pre-native ORM layout, including the sealed-row boundary.
import type { Definition } from "../../../services/nrpc";
import { service as v1 } from "./logs-v1";
export const service: Definition = {
	layout: "columns",
	schemas: {
		log_events: {
			ts: "int",
			source: "text",
			level: "int",
			code: "int",
			message: "text",
		},
		partition: { coldCount: "int" },
	},
	migrations: [
		v1.migrations[0],
		(t) => {
			t.log_events = t.hot.concat(t.cold);
			t.partition = [{ coldCount: t.cold.length }];
			t.hot = [];
			t.cold = [];
		},
	],
	run: (tx, method, args) => {
		if (method !== "write") throw "unknown_method";
		tx.db.tables.log_events = [args[0]].concat(tx.rows("log_events"));
		tx.dirty = true;
		return null;
	},
};
