import { repository } from "../../../../services/repository";
export const service = repository(
	{
		usage_events: "listUsage:list inspectUsage:count",
		usage_solutions: "",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "recordUsage") {
			for (const event of p) tx.insert("usage_events", event);
			return { inserted: p.length };
		}
		if (m === "linkFunctions") {
			let linked = 0;
			for (const func of v) {
				const id = JSON.stringify([p, func]);
				if (!tx.find("usage_solutions", id)) {
					tx.insert("usage_solutions", { id, solution: p, function: func });
					linked++;
				}
			}
			return { linked };
		}
		if (m === "unlinkFunction")
			return tx.remove("usage_solutions", JSON.stringify([p, v]));
		const links = tx.rows("usage_solutions");
		if (m === "listSolutionFunctions")
			return links.filter((r) => !p || r.solution === p);
		const filters = p || {};
		const events = tx
			.rows("usage_events")
			.filter(
				(r) =>
					(!filters.function || r.function === filters.function) &&
					(!filters.user || r.user === filters.user) &&
					(!filters.dateFrom || r.date >= filters.dateFrom) &&
					(!filters.dateTo || r.date <= filters.dateTo),
			);
		if (m === "getUsageTotal") return { total: events.length };
		if (m === "getUsageBySolution") {
			const result: any[] = [];
			for (const link of links) {
				if (filters.solution && filters.solution !== link.solution) continue;
				if (result.some((r) => r.solution === link.solution)) continue;
				const users: string[] = [];
				let total = 0,
					last = "";
				for (const event of events) {
					if (
						!links.some(
							(l) =>
								l.solution === link.solution && l.function === event.function,
						)
					)
						continue;
					total++;
					if (event.user && !users.some((u) => u === event.user))
						users.push(event.user);
					if (event.date > last) last = event.date;
				}
				const summary: any = {
					solution: link.solution,
					total,
					users: users.length,
				};
				if (last) summary.lastUsedAt = last;
				result.push(summary);
			}
			return result;
		}
		throw "unknown_method";
	},
);
