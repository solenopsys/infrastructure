import { repository } from "../../../../services/repository";
export const service = repository({
	scripts:
		"saveScript:path:path readScript:get deleteScript:delete listScripts:list",
});

service.block = true;
