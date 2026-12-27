import { repository } from "../../../../services/repository";
export const service = repository(
	{
		pins: "listIndicators:all unpinIndicator:delete",
		charts: "getChartCache:get",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "pinIndicator") {
			if (tx.find("pins", p.widgetId)) return tx.patch("pins", p.widgetId, p);
			p.id = p.widgetId;
			return tx.insert("pins", p);
		}
		if (m === "clearIndicators") {
			tx.db.tables.pins = [];
			tx.dirty = true;
			return null;
		}
		if (m === "setChartCache") {
			if (tx.find("charts", p)) tx.patch("charts", p, { data: v });
			else tx.insert("charts", { id: p, key: p, data: v });
			return null;
		}
		throw "unknown_method";
	},
);
