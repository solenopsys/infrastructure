import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.events = [];
		},
	],
	run: (tx, m, a) => {
		if (m === "publish") {
			if (!a[0].entityId || !a[0].type || !a[0].service)
				throw "invalid_arguments";
			return tx.insert("events", a[0]).id;
		}
		if (m === "listEvents") return tx.rows("events").slice(a[0], a[0] + a[1]);
		throw "unknown_method";
	},
};
