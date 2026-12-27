import { page } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.chunk_metadata = [];
		},
	],
	run: (tx, m, a) => {
		const t = "chunk_metadata",
			hash = m === "save" ? a[0].cacheKey : a[0],
			row = tx.find(t, hash);
		if (m === "save" || m === "saveWithHash") {
			const i = m === "save" ? 0 : 1,
				ref = a[i];
			if (!ref.cacheKey || !hash || ref.sizeBytes < 0)
				throw "invalid_arguments";
			if (row) {
				if (row.ref.cacheKey !== ref.cacheKey) throw "conflict";
				tx.patch(t, hash, { refs: row.refs + 1 });
			} else
				tx.insert(t, {
					id: hash,
					ref,
					refs: 1,
					compression: a[i + 2] || "none",
					originalSize: a[i + 1] || ref.sizeBytes,
					owner: a[i + 3] || "",
				});
			return hash;
		}
		if (m === "exists") return !!row;
		if (m === "list")
			return page(
				tx.rows(t).map((r) => r.id),
				a[0],
			);
		if (m === "storeStatistic")
			return {
				totalChunks: tx.rows(t).length,
				totalSize: tx.rows(t).reduce((sum, r) => sum + r.ref.sizeBytes, 0),
			};
		if (!row) throw "not_found";
		if (m === "delete") {
			if (row.refs === 1) tx.remove(t, hash);
			else tx.patch(t, hash, { refs: row.refs - 1 });
			return null;
		}
		if (m === "get") return row.ref;
		if (m === "getWithMeta")
			return {
				dataRef: row.ref,
				compression: row.compression,
				originalSize: row.originalSize,
			};
		throw "unknown_method";
	},
};
