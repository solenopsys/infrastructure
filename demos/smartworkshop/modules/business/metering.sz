import { repository } from "../../../../services/repository";
export const service = repository(
	{
		meter_samples: "",
		meter_billed: "",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "claimDay") {
			const id = JSON.stringify([p, v, a[2]]);
			if (tx.find("meter_billed", id)) return false;
			tx.insert("meter_billed", { id, date: p, owner: v, resource: a[2] });
			return true;
		}
		if (m === "record") {
			for (const sample of p) tx.insert("meter_samples", sample);
			return { inserted: p.length };
		}
		if (m === "dailyTotals") {
			const result: any[] = [];
			for (const row of tx.rows("meter_samples")) {
				if (
					p &&
					((p.owner && row.owner !== p.owner) ||
						(p.from && row.at < p.from) ||
						(p.to && row.at > p.to))
				)
					continue;
				const date = (row.at || row.createdAt).slice(0, 10);
				const found = result.find(
					(r) =>
						r.date === date &&
						r.resource === row.resource &&
						r.owner === row.owner,
				);
				if (found) found.amount += row.amount;
				else
					result.push({
						date,
						resource: row.resource,
						owner: row.owner,
						amount: row.amount,
					});
			}
			return result;
		}
		throw "unknown_method";
	},
);
