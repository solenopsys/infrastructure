import type { Row } from "./orm";
export function tableQuery(
	version: string,
	plan: Row,
	rows: string[][] = [],
	page: Row = {},
) {
	const limit = page.limit == null ? 100 : page.limit,
		offset = page.offset == null ? 0 : page.offset;
	if (
		typeof limit !== "number" ||
		typeof offset !== "number" ||
		limit < 0 ||
		limit > 100 ||
		offset < 0 ||
		offset > 1000000 ||
		offset % 1 ||
		limit % 1
	)
		throw "invalid_arguments";
	return {
		entity: "sql",
		key: version,
		op:
			plan.kind === "select" || plan.kind === "count" ? "sqlRead" : "sqlWrite",
		value: { plan, rows },
		limit,
		offset,
	};
}
export function analyze(query: Row) {
	query.prefix = "analyze";
	return query;
}
