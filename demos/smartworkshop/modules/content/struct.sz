import { page } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.paths = [];
		},
	],
	run: (tx, m, a) => {
		const path = a[0],
			t = "paths";
		if (m === "saveJson") {
			if (typeof path !== "string" || !path) throw "invalid_arguments";
			if (tx.find(t, path)) tx.patch(t, path, { value: a[1] });
			else tx.insert(t, { id: path, value: a[1] });
			return path;
		}
		if (m === "deleteJson") {
			tx.remove(t, path);
			return null;
		}
		if (m === "listJson")
			return page(
				tx.rows(t).map((r) => r.id),
				path,
			);
		const read = (key: string) => {
			const row = tx.find(t, key);
			return row ? row.value : null;
		};
		if (m === "readJson") return read(path);
		if (m === "readJsonBatch") return path.map(read);
		throw "unknown_method";
	},
};

service.block = true;
