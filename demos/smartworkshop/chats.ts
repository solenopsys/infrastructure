import { repository } from "../../services/repository";
export const service = repository(
	{
		rooms:
			"createRoom:create getRoom:get updateRoom:update deleteRoom:delete listRooms:list inspectChats:count",
		members: "listRoomUsers:by:roomId",
		contexts: "listContexts:list",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "addRoomUser" || m === "removeRoomUser") {
			if (!tx.find("rooms", p)) throw "not_found";
			const id = JSON.stringify([p, v]);
			if (m === "addRoomUser")
				tx.insert("members", {
					id,
					roomId: p,
					userId: v,
					role: a[2] || "member",
				});
			else tx.remove("members", id);
			return null;
		}
		throw "unknown_method";
	},
);
