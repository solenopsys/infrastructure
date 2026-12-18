import { ordered, page, match } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.file_metadata = [];
			t.file_chunks = [];
			t.file_collections = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			files = "file_metadata",
			chunks = "file_chunks",
			groups = "file_collections";
		if (m === "save") return tx.insert(files, p).id;
		if (m === "saveCollection") return tx.insert(groups, p).id;
		if (m === "getCollection") return tx.find(groups, p);
		if (m === "listCollections") return page(tx.rows(groups), p);
		if (m === "deleteCollection") {
			tx.remove(groups, p);
			return null;
		}
		if (m === "listByCollection")
			return tx.rows(files).filter((r) => r.collectionId === p);
		if (m === "list")
			return page(
				tx.rows(files).filter((r) => match(r, p.filter || {})),
				p,
			);
		if (m === "saveChunk") {
			if (!tx.find(files, p.fileId)) throw "not_found";
			if (
				tx
					.rows(chunks)
					.some((r) => r.fileId === p.fileId && r.chunkNumber === p.chunkNumber)
			)
				throw "conflict";
			tx.insert(chunks, p);
			return p.hash;
		}
		if (m === "getChunks" || m === "materialize") {
			const rows = ordered(
				tx.rows(chunks).filter((r) => r.fileId === p),
				"chunkNumber",
				false,
			);
			if (m === "getChunks") return rows;
			const metadata = tx.find(files, p);
			if (!metadata || rows.length !== metadata.chunksCount) throw "incomplete";
			return {
				ref: { cacheKey: metadata.hash, sizeBytes: metadata.fileSize },
				metadata,
				blocks: rows.map((r) => r.hash),
			};
		}
		if (m === "get") return tx.find(files, p);
		if (m === "update") {
			tx.patch(files, p, a[1]);
			return null;
		}
		if (m === "delete") {
			tx.remove(files, p);
			tx.db.tables.file_chunks = tx.rows(chunks).filter((r) => r.fileId !== p);
			return null;
		}
		throw "unknown_method";
	},
};
