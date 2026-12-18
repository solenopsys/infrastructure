import { repository } from "../../../../services/repository";
export const service = repository(
	{
		contexts: "listContexts:list",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		const t = "contexts";
		if (m === "saveContext") {
			const id = (p.language || "en") + "/" + p.name;
			p.id = id;
			return tx.find(t, id) ? tx.patch(t, id, p) : tx.insert(t, p);
		}
		if (m === "getContext")
			return (
				tx.find(t, (v || "en") + "/" + p) ||
				tx.find(t, "en/" + p) ||
				tx.rows(t).find((r) => r.name === p)
			);
		if (m === "deleteContext") {
			let removed = false;
			for (const row of tx.rows(t))
				if (row.name === p && (!v || row.language === v))
					removed = tx.remove(t, row.id);
			return removed;
		}
		throw "unknown_method";
	},
);

service.block = true;
