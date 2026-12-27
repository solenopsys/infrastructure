import { merge, page } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.thread_index = [];
			t.messages = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			v = a[1],
			index = "thread_index",
			messages = "messages";
		if (m === "registerThread") {
			if (!tx.find(index, p))
				tx.insert(index, { id: p, threadId: p, kind: v, tags: [] });
			return null;
		}
		if (m === "listThreads") return page(tx.rows(index), p);
		if (m === "saveMessage") {
			const id = p.id || "m" + (tx.db.revision + 1);
			const entry = merge({ timestamp: tx.epochMs }, p);
			tx.insert(messages, { threadId: p.threadId, messageId: id, entry });
			return id;
		}
		const versions = tx.rows(messages).filter((r) => r.threadId === p);
		const unpack = (row: any) => merge({ id: row.messageId }, row.entry);
		if (m === "readThreadAllVersions") return versions.map(unpack);
		if (m === "readMessageVersions")
			return versions.filter((r) => r.messageId === v).map(unpack);
		if (m === "readMessage") {
			const found = versions.find((r) => r.messageId === v);
			if (!found) throw "not_found";
			return unpack(found);
		}
		if (m === "readThread") {
			const result: any[] = [];
			for (const row of versions)
				if (!result.some((r) => r.id === row.messageId))
					result.push(unpack(row));
			return result;
		}
		if (m === "deleteThread") {
			tx.db.tables.messages = tx.rows(messages).filter((r) => r.threadId !== p);
			tx.remove(index, p);
			tx.dirty = true;
			return versions.length;
		}
		throw "unknown_method";
	},
};
