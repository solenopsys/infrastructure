import { repository } from "../../../../services/repository";
export const service = repository(
	{
		static_meta:
			"setData:save setMeta:save getMeta:get listMeta:list getOneByStatus:get:status setStatus:set:status deleteMeta:delete deleteEntry:delete inspectCacheEntries:count",
	},
	(tx, m, a) => {
		if (m === "getData") {
			const row = tx.find("static_meta", a[0]);
			return row ? row.content : null;
		}
		if (m === "flush") {
			const removed = tx.rows("static_meta").length;
			tx.db.tables.static_meta = [];
			tx.dirty = true;
			return { removed };
		}
		throw "unknown_method";
	},
);
