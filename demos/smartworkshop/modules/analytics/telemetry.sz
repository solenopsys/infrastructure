import { ordered, page, match } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	layout: "columns",
	migrations: [
		(t) => {
			t.hot = [];
			t.cold = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			hot = tx.rows("hot"),
			cold = tx.rows("cold");
		if (m === "writeBatch" || m === "write") {
			const batch = m === "write" ? [p] : p;
			for (const e of batch) {
				if (
					!e.device_id ||
					!e.param ||
					typeof e.value !== "number" ||
					typeof e.ts !== "number"
				)
					throw "invalid_arguments";
				hot.push({
					ts: e.ts,
					device_id: e.device_id,
					param: e.param,
					value: e.value,
					unit: e.unit || "",
				});
			}
			tx.dirty = true;
			return m === "write" ? null : batch.length;
		}
		if (m === "archiveHotToCold") {
			const count = hot.length;
			tx.db.tables.cold = cold.concat(hot);
			tx.db.tables.hot = [];
			tx.dirty = count > 0;
			return count;
		}
		if (m === "listCold" || m === "listHot") {
			const rows = (m === "listCold" ? cold : hot).filter(
				(r) =>
					match(r, { device_id: p.device_id, param: p.param }) &&
					match(r, p.filter || {}) &&
					(p.from_ts == null || r.ts >= p.from_ts) &&
					(p.to_ts == null || r.ts <= p.to_ts),
			);
			return page(ordered(rows, "ts", true), p);
		}
		if (m === "getStatistic") {
			const byDevice: Record<string, number> = {},
				byParam: Record<string, number> = {};
			for (const row of hot.concat(cold)) {
				byDevice[row.device_id] = (byDevice[row.device_id] || 0) + 1;
				byParam[row.param] = (byParam[row.param] || 0) + 1;
			}
			return {
				totalHot: hot.length,
				totalCold: cold.length,
				byDevice,
				byParam,
				devices: Object.keys(byDevice).length,
				parameters: Object.keys(byParam).length,
			};
		}
		throw "unknown_method";
	},
};
