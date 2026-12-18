// zRun reconstructs a bounded working set. Only changed records cross VSR.
export type Row = Record<string, any>;
export type Snapshot = {
	version: number;
	revision: number;
	tables: Record<string, Row[]>;
	receipts: Row[];
};
export type Migration = (tables: Snapshot["tables"]) => void;

export function migrate(db: Snapshot, migrations: Migration[]) {
	if (db.version > migrations.length) throw "schema_too_new";
	while (db.version < migrations.length) {
		migrations[db.version](db.tables);
		db.version++;
	}
}
export function merge(row: Row, patch: Row) {
	for (const key of Object.keys(patch)) {
		if (key === "__proto__" || key === "constructor" || key === "prototype")
			throw "invalid_arguments";
		if (key !== "id") row[key] = patch[key];
	}
	return row;
}
export function match(row: Row, where: Row) {
	for (const key of Object.keys(where)) {
		const x = row[key],
			v = where[key];
		if (typeof v === "object" && v !== null) {
			for (const op of Object.keys(v)) {
				const y = v[op];
				if (op === "gt") {
					if (!(x > y)) return false;
					continue;
				}
				if (op === "lt") {
					if (!(x < y)) return false;
					continue;
				}
				if (op === "startsWith") {
					if (typeof x !== "string" || !x.startsWith(y)) return false;
					continue;
				}
				if (
					op === "eq"
						? x !== y
						: op === "notEq"
							? x === y
							: op === "in"
								? !y.some((v: any) => v === x)
								: op === "notIn"
									? y.some((v: any) => v === x)
									: op === "gte"
										? !(x >= y)
										: op === "lte"
											? !(x <= y)
											: op === "between"
												? !(x >= y[0] && x <= y[1])
												: op === "contains"
													? typeof x !== "string" || x.indexOf(y) < 0
													: op === "isNull"
														? x != null
														: op === "isNotNull"
															? x == null
															: true
				)
					return false;
			}
		} else if (v !== undefined && x !== v) return false;
	}
	return true;
}
export function page(rows: Row[], params: Row) {
	const offset = params.offset || 0,
		limit = params.limit == null ? 100 : params.limit;
	if (offset < 0 || limit < 0 || offset % 1 || limit % 1)
		throw "invalid_arguments";
	return { items: rows.slice(offset, offset + limit), totalCount: rows.length };
}
export function transaction(db: Snapshot, now: string, epochMs: number) {
	const tx = {
		dirty: false,
		now,
		epochMs,
		db,
		rows: (name: string): Row[] => {
			const rows = db.tables[name];
			if (!Array.isArray(rows)) throw "missing_table";
			return rows;
		},
		find: (name: string, id: string) => tx.rows(name).find((r) => r.id === id),
		insert: (name: string, data: Row) => {
			if (!data || typeof data !== "object" || Array.isArray(data))
				throw "invalid_arguments";
			const id =
				data.id || name + "-" + (db.revision + 1) + "-" + tx.rows(name).length;
			if (tx.find(name, id)) throw "conflict";
			const row = merge({ id, createdAt: now, updatedAt: now }, data);
			db.tables[name] = [row].concat(tx.rows(name));
			tx.dirty = true;
			return row;
		},
		patch: (name: string, id: string, patch: Row) => {
			const row = tx.find(name, id);
			if (!row) throw "not_found";
			tx.dirty = true;
			merge(row, patch);
			row.updatedAt = now;
			return row;
		},
		remove: (name: string, id: string) => {
			if (!tx.find(name, id)) return false;
			db.tables[name] = tx.rows(name).filter((r) => r.id !== id);
			tx.dirty = true;
			return true;
		},
	};
	return tx;
}
export type Tx = ReturnType<typeof transaction>;

// The zRun native array sort does not use a comparator on every build.
export function ordered(rows: Row[], field: string, descending: boolean) {
	const result: Row[] = [];
	for (const row of rows) {
		let i = result.length;
		result.push(row);
		while (
			i > 0 &&
			(descending
				? result[i - 1][field] < row[field]
				: result[i - 1][field] > row[field])
		) {
			result[i] = result[i - 1];
			i = i - 1;
		}
		result[i] = row;
	}
	return result;
}

// Keep row slots stable on prepend. Header, receipts and changed rows are
// committed together against the head returned by readRows.
export function restore(records: Row): Snapshot {
	const header = records.header || {
		version: 0,
		revision: 0,
		lengths: {},
		count: 0,
	};
	const tables: Snapshot["tables"] = {};
	for (const name of Object.keys(header.lengths)) {
		const rows: Row[] = [];
		for (let i = header.lengths[name] - 1; i >= 0; i = i - 1)
			rows.push(records["r_" + name + "_" + i]);
		tables[name] = rows;
	}
	const receipts: Row[] = [];
	for (let i = 0; i < header.count; i++) receipts.push(records["op_" + i]);
	return {
		version: header.version,
		revision: header.revision,
		tables,
		receipts,
	};
}

export function changes(db: Snapshot, before: Row) {
	const lengths: Row = {};
	const live: Row = {};
	const updated: Row = {
		header: {
			version: db.version,
			revision: db.revision,
			lengths,
			count: db.receipts.length,
		},
	};
	for (const name of Object.keys(db.tables)) {
		const rows = db.tables[name];
		lengths[name] = rows.length;
		for (let i = 0; i < rows.length; i++) {
			const key = "r_" + name + "_" + i;
			live[key] = true;
			const row = rows[rows.length - 1 - i];
			if (JSON.stringify(row) !== before[key]) updated[key] = row;
		}
	}
	for (let i = 0; i < db.receipts.length; i++) {
		const key = "op_" + i;
		if (!before[key]) updated[key] = db.receipts[i];
	}
	for (const key of Object.keys(before)) {
		if (key.startsWith("r_") && !live[key]) updated[key] = null;
	}
	return updated;
}
