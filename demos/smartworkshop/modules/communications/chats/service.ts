import { indexService } from "../../../../../services/index-service";

const rooms = ["id", "threadId", "type", "createdBy", "visibility", "createdAt"];
const members = ["id", "roomId", "userId", "role", "joinedAt"];
export const service = indexService([
	{ name: "rooms", fields: rooms, indexes: [{ name: "rooms_thread", fields: ["threadId", "id"] }, { name: "rooms_created", fields: ["createdAt", "id"] }] },
	{ name: "room_users", fields: members, indexes: [{ name: "members_room", fields: ["roomId", "id"] }, { name: "members_user", fields: ["userId", "id"] }], reference: { field: "roomId", parent: "rooms" } },
], {
	indexRoom: { action: "insert", table: "rooms", fields: rooms },
	getRoomIndex: { action: "select", table: "rooms", filter: "id" },
	listRoomIndexes: { action: "select", table: "rooms", order: ["createdAt", "id"] },
	deleteRoomIndex: { action: "delete", table: "rooms", filter: "id" },
	indexRoomUser: { action: "insert", table: "room_users", fields: members },
	getRoomUserIndex: { action: "select", table: "room_users", filter: "id" },
	listRoomUserIndexes: { action: "select", table: "room_users", filter: "roomId", order: ["id"] },
	deleteRoomUserIndex: { action: "delete", table: "room_users", filter: "id" },
});
