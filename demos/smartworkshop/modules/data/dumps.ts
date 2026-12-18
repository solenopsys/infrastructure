import { repository } from "../../../../services/repository";
export const service = repository({
	snapshots: "listDumps:list",
});
