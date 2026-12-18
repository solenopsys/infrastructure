import { match, merge, page } from "./orm";
import type { Definition, Handler } from "./nrpc";

// Explicit method routing. Only declared tables and methods are addressable.
export function repository(
	routes: Record<string, string>,
	extra?: Handler,
): Definition {
	return {
		migrations: [
			(t) => {
				for (const table of Object.keys(routes)) t[table] = [];
			},
		],
		run: (tx, method, args) => {
			const p = args[0],
				value = args[1];
			for (const table of Object.keys(routes)) {
				for (const route of routes[table].split(" ")) {
					const parts = route.split(":");
					if (parts[0] !== method) continue;
					const op = parts[1],
						field = parts.length > 2 ? parts[2] : "id",
						rows = tx.rows(table);
					if (op === "create" || op === "id") {
						if (
							field !== "id" &&
							p[field] &&
							rows.some((r) => r[field] === p[field])
						)
							throw "conflict";
						const row = tx.insert(table, p);
						return op === "id" ? row.id : row;
					}
					if (op === "get") return rows.find((r) => r[field] === p);
					if (op === "set") return tx.patch(table, p, { [field]: value });
					if (op === "update") return tx.patch(table, p, value);
					if (op === "delete") return tx.remove(table, p);
					if (op === "save" || op === "path") {
						const id = p[field];
						if (!id) throw "invalid_arguments";
						const saved = tx.find(table, id)
							? tx.patch(table, id, p)
							: tx.insert(table, merge({ id }, p));
						return op === "path" ? id : saved;
					}
					if (op === "by") return rows.filter((r) => r[field] === p);
					const params = p || {},
						filters = params.filter || {};
					const selected = rows.filter(
						(r) =>
							match(r, filters) &&
							match(r, {
								status: params.status,
								owner: params.owner,
								category: params.category,
								staffId: params.staffId,
								type: params.type,
							}) &&
							(!params.from || r.createdAt >= params.from) &&
							(!params.to || r.createdAt <= params.to),
					);
					if (op === "list") return page(selected, params);
					if (op === "all") return selected;
					if (op === "enabled") return selected.filter((r) => r.enabled);
					if (op === "total")
						return selected.reduce((sum, r) => sum + r[field], 0);
					if (op === "count")
						return { totalCount: rows.filter((r) => match(r, params)).length };
				}
			}
			if (extra) return extra(tx, method, args);
			throw "unknown_method";
		},
	};
}
