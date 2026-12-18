import { organic, invoke, organicBatch } from "../../../../../services/client";
import { createClient } from "../../../zig-out/clients.client";
declare function __host(s: string): string;
declare function print(s: string): void;
const input = JSON.parse(JSON.parse(__host("")).cli.param);
const api = createClient(organic, input.auth, input.operationId);
const p = input.arg,
	b = input.second;
function run(m: string) {
	if (m === "batch") {
		const requests = [];
		for (const call of p)
			requests.push({
				service: "clients",
				method: call.method,
				args: call.args,
				auth: input.auth,
			});
		return organicBatch(requests);
	}
	if (m === "createClient") return api.createClient(p);
	if (m === "getClient") return api.getClient(p);
	if (m === "listClients" && !p) return api.listClients();
	if (m === "updateClient") return api.updateClient(p, b);
	if (m === "deleteClient") return api.deleteClient(p);
	if (m === "createContact") return api.createContact(p);
	if (m === "getContact") return api.getContact(p);
	if (m === "listContacts" && !b) return api.listContacts(p);
	if (m === "updateContact") return api.updateContact(p, b);
	if (m === "deleteContact") return api.deleteContact(p);
	return invoke(organic, "clients", m, [p, b], input.auth, input.operationId);
}
print(JSON.stringify(run(input.method)));
