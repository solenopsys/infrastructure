import { merge, page, match } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.equipment = [];
			t.equipment_logs = [];
			t.schedule_slots = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			t = "equipment",
			logs = "equipment_logs",
			slots = "schedule_slots";
		if (m === "registerEquipment" || m === "patchEquipment") {
			const data = m === "registerEquipment" ? p : a[1];
			if (
				data.deviceId &&
				tx.rows(t).some((r) => r.deviceId === data.deviceId && r.id !== p)
			)
				throw "conflict";
			if (m === "registerEquipment")
				return tx.insert(t, merge({ status: "idle" }, data)).id;
			tx.patch(t, p, data);
			return null;
		}
		if (m === "getEquipment") return tx.find(t, p);
		if (m === "deleteEquipment") return tx.remove(t, p);
		if (m === "updateState") {
			tx.patch(t, p, a[1]);
			return null;
		}
		if (m === "listEquipment")
			return page(
				tx
					.rows(t)
					.filter((r) =>
						match(r, {
							kind: p.kind,
							deviceId: p.deviceId,
							status: p.status,
							jobId: p.jobId,
							classifierNodeId: p.classifierNodeId,
						}),
					),
				p,
			);
		if (m === "createScheduleSlot" || m === "addLog") {
			if (!tx.find(t, p.equipmentId)) throw "not_found";
			if (m === "addLog")
				return tx.insert(logs, merge({ severity: "info" }, p)).id;
			if (!(p.startAt < p.endAt)) throw "invalid_arguments";
			return tx.insert(slots, merge({ status: "planned" }, p)).id;
		}
		if (m === "patchScheduleSlot") {
			const r = tx.patch(slots, p, a[1]);
			if (!(r.startAt < r.endAt)) throw "invalid_arguments";
			return null;
		}
		if (m === "listSchedule" || m === "listLogs") {
			const rows = tx
				.rows(m === "listSchedule" ? slots : logs)
				.filter(
					(r) =>
						match(r, {
							equipmentId: p.equipmentId,
							status: p.status,
							severity: p.severity,
							eventType: p.eventType,
						}) &&
						(!p.from || (r.endAt || r.createdAt) >= p.from) &&
						(!p.to || (r.startAt || r.createdAt) <= p.to),
				);
			return page(rows, p);
		}
		throw "unknown_method";
	},
};
