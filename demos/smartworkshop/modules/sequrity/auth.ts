import { repository } from "../../../../services/repository";
export const service = repository({
	oauth_clients:
		"createOAuthClient:path:clientId getOAuthClient:get updateOAuthClient:update listOAuthClients:all deleteOAuthClient:delete",
});
