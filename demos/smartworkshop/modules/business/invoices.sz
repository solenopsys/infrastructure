import { merge, page } from "../../../../services/orm";
import type { Definition } from "../../../../services/nrpc";
export const service: Definition = {
	migrations: [
		(t) => {
			t.invoices = [];
			t.invoice_lines = [];
		},
	],
	run: (tx, m, a) => {
		const p = a[0],
			t = "invoices",
			l = "invoice_lines",
			rows = tx.rows(t),
			lines = tx.rows(l);
		const status = (r: any) =>
			r.voidedAt
				? "void"
				: r.paidAt
					? "paid"
					: !r.issuedAt
						? "draft"
						: r.dueAt && r.dueAt < tx.now
							? "overdue"
							: "issued";
		const view = (r: any) => {
			const result = merge({ id: r.id, status: "" }, r);
			result.status = status(r);
			return result;
		};
		const full = (r: any) =>
			merge(view(r), {
				lines: tx.rows(l).filter((item) => item.invoiceId === r.id),
			});
		if (m === "createInvoice") {
			if (!p.lines.length) throw "invalid_arguments";
			const row = tx.insert(t, {
				owner: p.owner || "workshop",
				number: rows.length + 1,
				currency: p.currency || "USD",
				total: 0,
				periodFrom: p.periodFrom,
				periodTo: p.periodTo,
			});
			for (const line of p.lines) {
				if (
					line.sourceEntryId &&
					tx.rows(l).some((r) => r.sourceEntryId === line.sourceEntryId)
				)
					throw "conflict";
				line.invoiceId = row.id;
				row.total += line.amount;
				tx.insert(l, line);
			}
			return full(row);
		}
		if (m === "billedEntryIds")
			return p.filter((id: string) =>
				lines.some((r) => r.sourceEntryId === id),
			);
		if (m === "findByProviderRef") {
			const found = rows.find((r) => r.providerRef === p);
			return found ? view(found) : null;
		}
		if (m === "listInvoices")
			return page(
				rows
					.filter(
						(r) =>
							(!p.owner || r.owner === p.owner) &&
							(!p.status || status(r) === p.status),
					)
					.map(view),
				p,
			);
		const invoice = tx.find(t, p);
		if (m === "getInvoice") return invoice ? full(invoice) : null;
		if (!invoice) throw "not_found";
		if (m === "issueInvoice" && status(invoice) === "draft")
			return view(tx.patch(t, p, { issuedAt: tx.now, dueAt: a[1] }));
		if (m === "voidInvoice" && !invoice.paidAt)
			return view(tx.patch(t, p, { voidedAt: tx.now }));
		if (m === "markPaid") {
			const ref = a[1].providerRef;
			if (!ref || !invoice.issuedAt || invoice.voidedAt)
				throw "invalid_arguments";
			if (invoice.paidAt || rows.some((r) => r.providerRef === ref))
				return false;
			tx.patch(t, p, {
				providerRef: ref,
				provider: a[1].provider,
				paidAt: a[1].paidAt || tx.now,
			});
			return true;
		}
		throw "conflict";
	},
};
