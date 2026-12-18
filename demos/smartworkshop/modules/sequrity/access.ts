import { repository } from "../../../../services/repository";
export const service = repository(
	{
		tags: "",
		presets: "getAllPresets:all getPreset:get deletePreset:delete",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		const id = JSON.stringify([p, v]);
		if (m === "addTagToUser") {
			if (!tx.find("tags", id)) tx.insert("tags", { id, userId: p, tag: v });
			return null;
		}
		if (m === "removeTagFromUser") {
			tx.remove("tags", id);
			return null;
		}
		if (m === "getTagsOfUser")
			return tx
				.rows("tags")
				.filter((r) => r.userId === p)
				.map((r) => r.tag);
		if (m === "createPreset") {
			tx.insert("presets", { id: p, name: p, permissions: v });
			return null;
		}
		if (m === "updatePreset") {
			tx.patch("presets", p, { permissions: v });
			return null;
		}
		throw "unknown_method";
	},
);
service.layout = "kv";
