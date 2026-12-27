import { merge, page, match } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.requests = [];
			t.request_processing = [];
			t.requirements = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			t = "requests",
			h = "request_processing";
		if (m === "createRequest") {
			if (!p.fields) throw "invalid_arguments";
			const request = tx.insert(t, merge({ status: "new", files: {} }, p));
			tx.insert(h, {
				requestId: request.id,
				status: request.status,
				actor: "workshop",
				comment: "",
			});
			return request.id;
		}
		if (m === "getRequest") return tx.find(t, p);
		if (m === "listRequests")
			return page(
				tx
					.rows(t)
					.filter(
						(r) =>
							match(r, p.filter || {}) &&
							match(r, { status: p.status, source: p.source }),
					),
				p,
			);
		if (m === "updateStatus" || m === "patchRequest") {
			const r = tx.patch(t, p, m === "updateStatus" ? { status: a[1] } : a[1]);
			tx.insert(h, {
				requestId: p,
				status: r.status,
				actor: a[2],
				comment: a[3] || "",
			});
			return null;
		}
		if (m === "listProcessing")
			return tx.rows(h).filter((r) => r.requestId === p);
		if (m === "inspectRequests")
			return { totalCount: tx.rows(t).filter((r) => match(r, p || {})).length };
		if (m === "listRequestRequirementProfiles") return tx.rows("requirements");
		if (m === "getRequestRequirementProfile") return tx.find("requirements", p);
		throw "unknown_method";
	},
};
