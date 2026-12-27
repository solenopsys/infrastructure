import { organic } from "../../../services/client";
import { createClient as orders } from "../zig-out/orders.client";
import { createClient as requests } from "../zig-out/requests.client";
import { createClient as events } from "../zig-out/events.client";

declare function __host(data: string): string;
declare function print(data: string): void;

const input = JSON.parse(JSON.parse(__host("")).cli.param);
const auth = input.auth;
if (input.method === "summary") {
	const list = orders(organic, auth).listOrders({ offset: 0, limit: 20 });
	print(
		JSON.stringify({
			orders: list.totalCount,
			events: events(organic, auth).listEvents(0, 20).length,
		}),
	);
} else if (input.method === "intake" && input.operationId) {
	const id = requests(organic, auth, input.operationId).createRequest(
		input.request,
	);
	const event = events(organic, auth, input.operationId).publish({
		type: "request.created",
		service: "requests",
		entityId: id,
	});
	print(JSON.stringify({ id, event }));
} else throw "invalid_arguments";
