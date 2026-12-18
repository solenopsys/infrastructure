// Static SQL subset. Parse at build time, bind only values in the guest.
type Spec = {
	name: string;
	fields: string[];
	indexes: { name: string; fields: string[] }[];
	reference?: { field: string; parent: string };
};
export function compileSql(source: string) {
	const tables: Spec[] = [];
	const plans: Record<string, unknown> = Object.create(null);
	const list = (s: string) => s.split(",").map((x) => x.trim());
	function table(name: string) {
		const t = tables.find((t) => t.name === name);
		if (!t) throw Error("Unknown SQL table " + name);
		return t;
	}
	function fields(t: Spec, names: string[]) {
		for (const n of names)
			if (!t.fields.includes(n)) throw Error("Unknown field " + n);
		return names;
	}
	for (const part of source.split(";")) {
		let sql = part.trim().replace(/\s+/g, " ");
		if (!sql) continue;
		const label = /^-- name: (\w+) /.exec(sql);
		if (label) {
			sql = sql.slice(label[0].length);
			if (label[1] in plans || label[1] === "migrate")
				throw Error("Duplicate SQL statement " + label[1]);
		}
		const fail = () => {
			throw Error("Unsupported SQL: " + sql);
		};
		let m: RegExpExecArray | null;
		if (!label && (m = /^CREATE TABLE (\w+) \((.+)\)$/i.exec(sql))) {
			if (tables.some((t) => t.name === m![1])) fail();
			const t: Spec = { name: m[1], fields: [], indexes: [] };
			for (const item of list(m[2])) {
				const col =
					/^(\w+) TEXT (PRIMARY KEY|NOT NULL)(?: REFERENCES (\w+)\((\w+)\) ON DELETE CASCADE)?$/i.exec(
						item,
					);
				if (!col) throw Error("Invalid SQL column " + item);
				if (
					t.fields.includes(col[1]) ||
					(t.fields.length === 0) !== (col[2].toUpperCase() === "PRIMARY KEY")
				)
					fail();
				if (col[3]) {
					const parent = table(col[3]);
					if (
						t.reference ||
						parent.reference ||
						parent.fields[0] !== col[4] ||
						!t.fields.length
					)
						fail();
					t.reference = { field: col[1], parent: parent.name };
				}
				t.fields.push(col[1]);
			}
			tables.push(t);
			continue;
		}
		if (!label && (m = /^CREATE INDEX (\w+) ON (\w+) ?\((.+)\)$/i.exec(sql))) {
			const t = table(m[2]);
			if (t.indexes.some((index) => index.name === m![1])) fail();
			t.indexes.push({ name: m[1], fields: fields(t, list(m[3])) });
			continue;
		}
		if (!label) throw Error("Expected named SQL statement " + sql);
		const name = label[1];
		if ((m = /^INSERT INTO (\w+) ?\((.+)\) VALUES ?\((.+)\)$/i.exec(sql))) {
			const t = table(m[1]),
				cols = list(m[2]),
				args = list(m[3]);
			if (
				cols.join(",") !== t.fields.join(",") ||
				args.length !== cols.length ||
				args.some((x) => x !== "?")
			)
				fail();
			plans[name] = { kind: "insert", table: t.name, fields: cols };
		} else if ((m = /^UPDATE (\w+) SET (.+) WHERE (\w+) = \?$/i.exec(sql))) {
			const t = table(m[1]),
				cols = fields(
					t,
					list(m[2]).map((s) => s.replace(/ = \?$/, "")),
				);
			if (
				m[3] !== t.fields[0] ||
				cols.some((c) => c === m![3] || c === t.reference?.field) ||
				cols.map((c) => c + " = ?").join(", ") !== m[2]
			)
				fail();
			plans[name] = {
				kind: "update",
				table: t.name,
				filter: m[3],
				fields: cols,
			};
		} else if ((m = /^DELETE FROM (\w+) WHERE (\w+) = \?$/i.exec(sql))) {
			if (table(m[1]).fields[0] !== m[2]) fail();
			plans[name] = { kind: "delete", table: m[1], filter: m[2] };
		} else if (
			(m =
				/^SELECT (\*|COUNT\(\*\)) FROM (\w+)(?: JOIN (\w+) ON (\w+\.\w+) = (\w+\.\w+))?(?: WHERE (\w+) = \?)?(?: ORDER BY (.+?) LIMIT \? OFFSET \?)?$/i.exec(
					sql,
				))
		) {
			const t = table(m[2]),
				join = m[3] || "",
				filter = m[6] || "",
				order = m[7] ? fields(t, list(m[7])) : [];
			if (filter) fields(t, [filter]);
			if (
				join &&
				(join !== t.reference?.parent ||
					filter !== t.reference.field ||
					m[4] !== t.name + "." + filter ||
					m[5] !== join + "." + table(join).fields[0])
			)
				fail();
			const count = m[1] !== "*";
			if (
				count
					? order.length || join
					: (filter === t.fields[0]) === !!order.length
			)
				fail();
			plans[name] = {
				kind: count ? "count" : "select",
				table: t.name,
				filter,
				order,
				join,
			};
		} else fail();
	}
	if (!tables.length) throw Error("Missing tables");
	return { ...plans, migrate: { kind: "create", tables } };
}
