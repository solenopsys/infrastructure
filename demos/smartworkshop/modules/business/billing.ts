import { repository } from "../../../../services/repository";
export const service = repository({
	billing_entries:
		"addEntry:id getEntry:get listEntries:list total:total:amount",
});
