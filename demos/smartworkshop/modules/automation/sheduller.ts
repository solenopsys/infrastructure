import { repository } from "../../../../services/repository";
export const service = repository({
	crons:
		"createCron:create updateCron:update deleteCron:delete getCron:get listCrons:list inspectCrons:count",
	history: "recordHistory:create listHistory:list inspectHistory:count",
});
