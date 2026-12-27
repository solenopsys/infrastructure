import { page, match } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	layout: "columns",
	migrations: [
		(tables) => {
			tables.hot = [];
			tables.cold = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			hot = tx.rows("hot"),
			cold = tx.rows("cold");
		if (m === "write" || m === "writeBatch") {
			const batch = m === "write" ? [p] : p;
			for (const e of batch) hot.push(e);
			tx.dirty = true;
			return m === "write" ? null : batch.length;
		}
		if (m === "listHot" || m === "listCold")
			return page(
				(m === "listHot" ? hot : cold).filter((r) => match(r, p.filter || {})),
				p,
			);
		if (m === "archiveHotToCold") {
			tx.db.tables.cold = cold.concat(hot);
			tx.db.tables.hot = [];
			tx.dirty = hot.length > 0;
			return hot.length;
		}
		if (m === "inspectLogs" || m === "inspectEvents")
			return {
				totalCount: hot.concat(cold).filter((r) => match(r, p || {})).length,
			};
		if (m === "getStatistic")
			return { totalHot: hot.length, totalCold: cold.length };
		throw "unknown_method";
	},
};
