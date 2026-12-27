import { organic, invoke } from "../../../../../services/client";
declare function __host(s: string): string;
declare function print(s: string): void;
const input = JSON.parse(JSON.parse(__host("")).cli.param);
print(JSON.stringify(invoke(organic, "chats", input.method, [input.arg, input.second], input.auth, input.operationId)));
