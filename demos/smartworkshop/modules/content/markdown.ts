import { repository } from "../../../../services/repository";
export const service = repository({
	markdown: "saveMd:path:path readMd:get listOfMd:list",
});

service.block = true;
