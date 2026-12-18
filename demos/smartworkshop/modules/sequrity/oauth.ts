import { repository } from "../../../../services/repository";
export const service = repository(
	{
		oauth_providers:
			"getProvider:get updateProvider:update deleteProvider:delete listProviders:all listEnabledProviders:enabled",
		states: "deleteState:delete",
	},
	(tx, m, a) => {
		const p = a[0],
			providers = "oauth_providers",
			states = "states";
		if (m === "createProvider") {
			p.id = p.provider;
			tx.insert(providers, p);
			return null;
		}
		if (m === "enableProvider" || m === "disableProvider") {
			tx.patch(providers, p, { enabled: m === "enableProvider" });
			return null;
		}
		if (m === "isProviderEnabled") {
			const row = tx.find(providers, p);
			return !!row && !!row.enabled;
		}
		if (m === "createState") {
			if (!p.state || !p.expiresAt) throw "invalid_arguments";
			p.id = p.state;
			tx.insert(states, p);
			return null;
		}
		if (m === "getState" || m === "consumeState") {
			const row = tx.find(states, p);
			if (!row) return null;
			if (m === "consumeState" || row.expiresAt <= tx.epochMs)
				tx.remove(states, p);
			return row.expiresAt > tx.epochMs ? row : null;
		}
		if (m === "cleanupExpiredStates") {
			let count = 0;
			for (const row of tx.rows(states))
				if (row.expiresAt <= tx.epochMs) {
					tx.remove(states, row.id);
					count++;
				}
			return count;
		}
		throw "unknown_method";
	},
);
