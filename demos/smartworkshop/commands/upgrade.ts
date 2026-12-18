// Previous deployment used to verify forward migration of populated state.
import { service } from "../orders";
import { dispatch } from "../../../services/nrpc";
declare function __host(data: string): string;
declare function print(data: string): void;

service.migrations = service.migrations.slice(0, 1);
service.run = (tx, method, args) => {
	if (method !== "createOrder") throw "unknown_method";
	return tx.insert("orders", args[0]).id;
};
print(JSON.stringify(dispatch(JSON.parse(__host("")), service)));
