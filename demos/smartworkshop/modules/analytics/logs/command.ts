import { organic } from "../../../../../services/client";
import { createClient } from "../../../zig-out/logs.client";

declare function __host(data: string): string;
declare function print(data: string): void;
const input = JSON.parse(JSON.parse(__host("")).cli.param);
const client = createClient(organic, input.auth, input.operationId);
const arg = input.arg;
function run(method: string) {
	if (method === "write") {
		client.write(arg);
		return null;
	}
	if (method === "writeBatch") return client.writeBatch(arg);
	if (method === "listHot") return client.listHot(arg);
	if (method === "listCold") return client.listCold(arg);
	if (method === "describeSelection") return client.describeSelection(arg);
	if (method === "inspectLogs") return client.inspectLogs(arg);
	if (method === "getStatistic") return client.getStatistic(arg);
	if (method === "archiveHotToCold") return client.archiveHotToCold();
	throw "unknown_method";
}
print(JSON.stringify(run(input.method)));
