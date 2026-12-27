import { repository } from "../../../../services/repository";
export const service = repository(
	{
		conversations: "listOfChats:list getChat:get deleteChat:delete",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		const t = "conversations";
		if (m === "registerChat")
			return tx.insert(t, {
				id: p,
				threadId: p,
				name: v || p,
				messagesCount: 0,
				filesCount: 0,
				filesSize: 0,
			});
		const row = tx.find(t, p);
		if (!row) throw "not_found";
		if (m === "recordChatMessage")
			return tx.patch(t, p, { messagesCount: row.messagesCount + 1 });
		if (m === "recordChatFile")
			return tx.patch(t, p, {
				filesCount: row.filesCount + 1,
				filesSize: row.filesSize + (v || 0),
			});
		throw "unknown_method";
	},
);
