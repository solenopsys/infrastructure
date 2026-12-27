import { repository } from "../../../../services/repository";
export const service = repository(
	{
		phone_numbers:
			"getPhoneNumber:get deletePhoneNumber:delete listPhoneNumbers:list",
		configs:
			"saveLlmGateConfig:id getLlmGateConfig:get listLlmGateConfigs:all deleteLlmGateConfig:delete",
	},
	(tx, m, a) => {
		const table = "phone_numbers",
			rows = tx.rows(table);
		if (m === "getPrimaryPhoneNumber")
			return (
				rows.find((r) => r.primary && r.enabled) || rows.find((r) => r.enabled)
			);
		if (m === "savePhoneNumber" || m === "updatePhoneNumber") {
			const data = m === "savePhoneNumber" ? a[0] : a[1];
			if (data.primary)
				for (const row of rows)
					if (row.primary) tx.patch(table, row.id, { primary: false });
			if (m === "savePhoneNumber") {
				if (data.enabled == null) data.enabled = true;
				return tx.insert(table, data).id;
			}
			tx.patch(table, a[0], data);
			return null;
		}
		throw "unknown_method";
	},
);
service.layout = "kv";
