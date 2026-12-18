export type Call = {
	service: string;
	method: string;
	args: unknown[];
	auth?: string;
	deadlineMs?: number;
};
export type Transport = (call: Call) => unknown;
export type Client<T> = {
	[K in keyof T]: T[K] extends (...args: infer A) => infer R
		? (...args: A) => Awaited<R>
		: never;
};
export function invoke(
	send: Transport,
	service: string,
	method: string,
	args: unknown[],
	auth: string,
	operationId?: string,
): any {
	const params = operationId ? args.concat([{ $nrpc: { operationId } }]) : args;
	return send({ service, method, args: params, auth });
}
declare function __host(data: string): string;
export function organic(call: Call) {
	return JSON.parse(
		__host(
			JSON.stringify({
				op: "plugin.call",
				plugin: "nrpc",
				method: "call",
				payload: call,
			}),
		),
	);
}

// Organic sends the group sequentially over one QUIC connection.
export function organicBatch(requests: Call[]) {
	return JSON.parse(
		__host(
			JSON.stringify({
				op: "plugin.call",
				plugin: "nrpc",
				method: "callBatch",
				payload: { requests },
			}),
		),
	);
}
