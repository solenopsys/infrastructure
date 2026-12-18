import { ordered, merge, match, page } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(tables) => {
			tables.orders = [];
		},
		(tables) => {
			for (const row of tables.orders)
				if (row.quantity == null) row.quantity = 1;
		},
	],
	run: (tx, m, a) => {
		const p = a[0] || {},
			id = a[0],
			t = "orders";
		const statuses = [
			"draft",
			"queued",
			"in_progress",
			"paused",
			"completed",
			"cancelled",
			"blocked",
		];
		if (m === "createOrder") {
			if (
				!p.modelName ||
				!p.productionMethod ||
				(p.status && !statuses.some((s) => s === p.status))
			)
				throw "invalid_arguments";
			return tx.insert(t, merge({ quantity: 1, status: "draft" }, p)).id;
		}
		if (m === "getOrder") return tx.find(t, id);
		if (m === "patchOrder" || m === "updateStatus") {
			const patch = m === "patchOrder" ? a[1] : { status: a[1] };
			if (
				patch.status !== undefined &&
				!statuses.some((s) => s === patch.status)
			)
				throw "invalid_arguments";
			const updated = tx.patch(t, id, patch);
			return m === "patchOrder" ? updated : null;
		}
		if (m === "inspectOrders")
			return { totalCount: tx.rows(t).filter((r) => match(r, p)).length };
		if (m === "listOrders") {
			const group = p.statusGroup;
			const inGroup = (s: string) =>
				p.status ||
				!group ||
				group === "all" ||
				group === s ||
				(group === "queued" && s === "draft") ||
				(group === "blocked" && (s === "paused" || s === "cancelled"));
			const rows = tx
				.rows(t)
				.filter(
					(r) =>
						inGroup(r.status) &&
						match(r, {
							requestId: p.requestId,
							status: p.status,
							productionMethod: p.productionMethod,
						}) &&
						match(r, p.filter || {}),
				);
			return page(ordered(rows, "updatedAt", true), p);
		}
		throw "unknown_method";
	},
};
