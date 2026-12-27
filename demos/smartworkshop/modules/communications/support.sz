import { repository } from "../../../../services/repository";
export const service = repository(
	{
		tickets:
			"createTicket:create getTicket:get listTickets:list setStatus:set:status",
		ticket_votes: "",
	},
	(tx, m, a) => {
		const p = a[0],
			v = a[1];

		if (m === "vote" || m === "unvote") {
			if (!tx.find("tickets", p)) throw "not_found";
			const t = "ticket_votes";
			if (m === "vote" && !tx.find(t, p)) tx.insert(t, { id: p, ticketId: p });
			if (m === "unvote") tx.remove(t, p);
			const count = tx.find(t, p) ? 1 : 0;
			tx.patch("tickets", p, { votes: count });
			return count;
		}
		throw "unknown_method";
	},
);
