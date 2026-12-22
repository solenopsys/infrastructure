import { organic } from "../../../../../services/client";
import { createClient } from "../../../zig-out/contexts.client";

declare function __host(data: string): string;
declare function print(data: string): void;

const input = JSON.parse(JSON.parse(__host("")).cli.param);
const client = createClient(organic, input.auth, input.operationId);
let result: unknown;

if (input.method === "saveContext") result = client.saveContext(input.arg);
else if (input.method === "getContext")
	result = client.getContext(input.arg, input.second);
else if (input.method === "listContexts")
	result = client.listContexts(input.arg || {});
else if (input.method === "deleteContext")
	result = client.deleteContext(input.arg, input.second);
else throw "unknown_method";

print(JSON.stringify(result));
