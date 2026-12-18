import { indexService } from "../../../../../services/index-service";

const calls = ["id", "startedAt", "phone", "threadId", "recordId", "audioId"];
const fragments = ["id", "callId", "audioId", "source", "timestampNs", "blockId"];
export const service = indexService([
	{ name: "calls", fields: calls, indexes: [{ name: "calls_started", fields: ["startedAt", "id"] }, { name: "calls_phone", fields: ["phone", "id"] }] },
	{ name: "fragments", fields: fragments, indexes: [{ name: "fragments_call", fields: ["callId", "id"] }], reference: { field: "callId", parent: "calls" } },
], {
	indexCall: { action: "insert", table: "calls", fields: calls },
	getCallIndex: { action: "select", table: "calls", filter: "id" },
	listCallIndexes: { action: "select", table: "calls", order: ["startedAt", "id"] },
	deleteCallIndex: { action: "delete", table: "calls", filter: "id" },
	indexFragment: { action: "insert", table: "fragments", fields: fragments },
	getFragmentIndex: { action: "select", table: "fragments", filter: "id" },
	listFragmentIndexes: { action: "select", table: "fragments", filter: "callId", order: ["id"] },
	deleteFragmentIndex: { action: "delete", table: "fragments", filter: "id" },
});
