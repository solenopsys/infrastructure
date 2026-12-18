// Preserve the original physical projection when constructing an upgrade fixture.
import { service as v1 } from "../streams";
import type { Definition } from "../../../services/nrpc";
const fields = {
	ts: "int",
	device_id: "text",
	param: "text",
	value: "float",
} as const;
export const service: Definition = {
	layout: v1.layout,
	migrations: v1.migrations,
	run: v1.run,
	schemas: { hot: fields, cold: fields },
};
