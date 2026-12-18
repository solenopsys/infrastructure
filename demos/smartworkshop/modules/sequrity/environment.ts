import { repository } from "../../../../services/repository";
export const service = repository(
	{
		users: "",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		const id = "workshop",
			t = "users";
		const current =
			tx.find(t, id) ||
			tx.insert(t, {
				id,
				windows: [],
				locale: "",
				commands: {},
				surfaces: {},
				layouts: [],
			});
		if (m === "getCurrent") return current;
		if (m === "saveLocale") return tx.patch(t, id, { locale: p });
		if (m === "saveWindows") return tx.patch(t, id, { windows: p });
		if (m === "saveCommandLayout") return tx.patch(t, id, { commands: p });
		if (m === "saveSurfaceLayout") return tx.patch(t, id, { surfaces: p });
		if (m === "saveLayout") {
			const layouts = current.layouts.filter((r: any) => r.scope !== p);
			layouts.push({ scope: p, pinned: v.pinned, unpinned: v.unpinned });
			return tx.patch(t, id, { layouts });
		}
		throw "unknown_method";
	},
);
service.layout = "kv";
