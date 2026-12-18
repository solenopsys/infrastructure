import { repository } from "../../services/repository";
export const service = repository({
	calls:
		"registerCall:create getCall:get updateCall:update listCalls:list inspectCalls:count deleteCall:delete",
	call_fragments: "saveFragment:create",
	recordings: "saveRecording:create getRecording:get",
});
