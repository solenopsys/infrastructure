import { repository } from "../../../../services/repository";
export const service = repository(
	{
		nodes: "addNode:id getNode:get getChildren:by:parentId listNodes:list",
		mappings: "setMapping:id listMappings:by:groupId",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "listRoots") return tx.rows("nodes").filter((r) => !r.parentId);
		const row = tx.rows("mappings").find((r) => r.groupId === p && r.key === v);
		if (m === "getMapping") return row;
		if (m === "resolveMapping") return row ? row.nodeId : null;
		if (m === "deleteMapping")
			return row ? tx.remove("mappings", row.id) : false;
		throw "unknown_method";
	},
);
